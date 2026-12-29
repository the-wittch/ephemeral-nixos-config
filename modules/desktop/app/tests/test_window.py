"""The window itself, drawn on a virtual screen: what it shows for each answer, and what a click runs."""

import json
import os
import tempfile
import time
import unittest

import fakes
from ephemeral_desktop import actions
from ephemeral_desktop.app import App
from ephemeral_desktop.widgets import Adw, Gio, GLib, Gtk

HOSTILE = "/etc/<b>it's</b> &amp; $(touch x) \"ü\""


def settle(seconds=0.0):
    """Lets the window catch up: until nothing is left to do, or for so long."""
    context, until = GLib.MainContext.default(), time.monotonic() + seconds
    while context.pending() or time.monotonic() < until:
        context.iteration(False)


def walk(widget):
    yield widget
    child = widget.get_first_child()
    while child:
        yield from walk(child)
        child = child.get_next_sibling()


class Line:
    """What the app is told when it is started, or started again while it runs."""

    def __init__(self, *arguments, **options):
        self.arguments, self.said = ["ephemeral-desktop", *arguments], []
        self.options = GLib.VariantDict.new(None)
        for name, value in options.items():
            self.options.insert_value(name.replace("_", "-"), GLib.Variant("s", value))

    def get_arguments(self):
        return self.arguments

    def get_options_dict(self):
        return self.options

    def printerr_literal(self, text):
        self.said.append(text)


class Case(unittest.TestCase):
    count = 0

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = folder.name
        os.makedirs(self.root + "/etc/ephemeral")
        os.makedirs(self.root + "/run/ephemeral-snapshots")
        self.write("/etc/ephemeral/release", "v1.2.3\n")
        self.write("/etc/ephemeral/desktop", "gnome\n")
        entries = [
            {"kind": "directory", "path": "/home", "declaredIn": ["modules/persist.nix"]},
            {"kind": "file", "path": "/etc/machine-id", "declaredIn": ["modules/persist.nix"]},
            {"kind": "directory", "path": "/var/lib/bluetooth", "declaredIn": ["modules/hardware.nix"]},
        ]
        self.write("/etc/ephemeral/kept.json", json.dumps({"version": 1, "entries": entries}))
        self.runner = fakes.Runner()
        environ = {"HOME": "/home/alice", "EPHEMERAL_ROOT": self.root, "TERMINAL": "ghostty"}
        flags = Gio.ApplicationFlags.NON_UNIQUE | Gio.ApplicationFlags.HANDLES_COMMAND_LINE
        self.app = App(self.runner, fakes.WORDS, flags, environ=environ, which=lambda name: "/bin/" + name, helper="/run")
        self.begin()

    def begin(self):
        # a name of its own, as the one before is still on the bus
        Case.count += 1
        self.app.set_application_id(f"io.github.the_wittch.Test{Case.count}")
        self.app.register()
        Gtk.Settings.get_default().set_property("gtk-enable-animations", False)
        self.open()

    def tearDown(self):
        if self.app.window:
            self.app.window.close()
        settle()
        self.app.quit()

    def write(self, path, text):
        with open(self.root + path, "w") as file:
            file.write(text)

    def open(self):
        self.app.activate()
        self.window = self.app.window
        self.pages = self.window.pages
        settle()

    def go(self, view):
        self.window.go(view)
        settle()
        return self.pages[view]

    def texts(self, widget=None):
        found = []
        for one in walk(widget or self.window):
            if one.get_mapped() and isinstance(one, (Gtk.Label, Gtk.Button, Gtk.Editable)):
                text = one.get_text() if isinstance(one, (Gtk.Editable, Gtk.Label)) else one.get_label()
                if text:
                    found.append(text)
        return found

    def shows(self, text, widget=None):
        settle()
        said = self.texts(widget)
        self.assertTrue(any(text in one for one in said), f"{text!r} isn't in {said}")

    def hides(self, text, widget=None):
        settle()
        self.assertFalse(any(text in one for one in self.texts(widget)), f"{text!r} is shown")

    def button(self, text, widget=None, nth=0):
        settle()
        found = []
        for one in walk(widget or self.window):
            if isinstance(one, Gtk.Button) and one.get_mapped():
                child = one.get_child()
                label = child.get_label() if isinstance(child, Adw.ButtonContent) else one.get_label()
                if text in (label, one.get_tooltip_text()):
                    found.append(one)
        self.assertGreater(len(found), nth, f"no button {text!r} in {self.texts(widget)}")
        return found[nth]

    def click(self, text, widget=None, nth=0):
        """As a pointer or the keyboard would: a button that's greyed out does nothing."""
        button = self.button(text, widget, nth)
        if button.is_sensitive():
            button.emit("clicked")
        settle()

    def row(self, title, widget=None):
        settle()
        for one in walk(widget or self.window):
            if isinstance(one, Adw.PreferencesRow) and one.get_title() == title:
                return one
        self.fail(f"no row {title!r}")

    def activate(self, title):
        self.row(title).activate()
        settle()

    def dialog(self):
        settle(0.1)
        return self.window.get_visible_dialog()

    def respond(self, response):
        self.dialog().emit("response", response)
        self.dialog().force_close()
        settle(0.1)

    def list(self, *apps, **more):
        self.runner.last(fakes.APPS).say(fakes.apps(*apps, **more))
        settle()

    def export(self, path, **more):
        answer = more.pop("answer", path)
        self.runner.last(["ephemeral", "persistence", "export", path]).say(fakes.path(answer, **more))
        settle()


class Start(Case):
    def test_cold(self):
        self.assertCountEqual([call.argv for call in self.runner.calls], [fakes.HEALTH, fakes.BACKUP, fakes.APPS])
        for view in ("kept", "lost", "apps", "system"):
            self.go(view)
        self.assertEqual(self.runner.count(fakes.LOST), 0)
        self.assertEqual(len(self.runner.calls), 3)
        self.assertEqual(self.runner.spawned, [])
        self.shows("v1.2.3")
        self.shows("GNOME")
        self.shows("2 places and your home")
        self.shows("not looked yet")

    def test_what_its_started_with_only_navigates(self):
        def run(*words, **options):
            code = self.app.do_command_line(Line(*words, **options))
            settle()
            return code

        window = self.app.window
        self.assertEqual(run(view="kept"), 0)
        self.assertEqual(self.window.stack.get_visible_child_name(), "kept")
        run(view="apps", search_apps="keepassxc; rm")
        self.assertEqual(self.window.stack.get_visible_child_name(), "apps")
        self.assertEqual(self.pages["apps"].search.get_text(), "keepassxc; rm")
        self.list(fakes.app("keepassxc"))
        self.assertIs(self.app.window, window)
        run(view="sideways")
        self.assertEqual(run("apps", "add", "keepassxc"), 2)
        self.assertEqual(self.runner.writes(), [])
        self.assertEqual(self.runner.spawned, [])

    def test_keys_and_actions(self):
        for name, keys in (("win.view::apps", "<Control>4"), ("win.refresh", "<Control>r"), ("win.find", "<Control>f")):
            self.assertEqual(self.app.get_accels_for_action(name)[0], keys)
        self.window.activate_action("win.find-app", None)
        settle()
        self.assertEqual(self.window.stack.get_visible_child_name(), "apps")
        self.assertTrue(self.window.get_focus().is_ancestor(self.pages["apps"].search))
        self.window.activate_action("win.view", GLib.Variant("s", "system"))
        for argv in (fakes.HEALTH, fakes.BACKUP, fakes.APPS):
            self.runner.last(argv).say(why="no answer")
        for view, argv in (("system", fakes.HEALTH), ("apps", fakes.APPS), ("lost", fakes.LOST)):
            self.go(view)
            before = self.runner.count(argv)
            self.window.activate_action("win.refresh", None)
            self.assertEqual(self.runner.count(argv), before + 1, view)
        for name in ("win.shortcuts", "win.about"):
            self.window.activate_action(name, None)
            self.assertIsNotNone(self.dialog(), name)
            self.dialog().force_close()
            settle(0.1)
        self.window.activate_action("win.menu", None)
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "menu"]])

    def test_closed_and_opened_again_while_saving(self):
        self.go("apps")
        self.list(fakes.app("one"))
        self.pages["apps"].tabs.set_active_name("all")
        self.click("Add")
        self.window.close()
        settle()
        self.assertIsNone(self.app.window)
        self.open()
        self.go("apps")
        self.list(fakes.app("one"), fakes.app("two", picked=True, state="add"))
        self.pages["apps"].tabs.set_active_name("all")
        self.shows("Saving…")
        self.assertFalse(self.button("Review…").is_sensitive())
        self.runner.last(["ephemeral", "apps", "add", "one"]).say()
        self.assertFalse(self.button("Review…").is_sensitive())
        self.list(fakes.app("one", picked=True, state="add"), fakes.app("two", picked=True, state="add"))
        self.assertTrue(self.button("Review…").is_sensitive())

    def test_search_boxes_have_a_name(self):
        for view in ("kept", "lost", "apps"):
            search = self.pages[view].search
            for part in (search, search.get_delegate()):
                self.assertTrue(Gtk.test_accessible_has_property(part, Gtk.AccessibleProperty.LABEL), view)

    def test_every_icon_is_there_whatever_the_theme(self):
        theme = Gtk.IconTheme(theme_name="none")
        self.assertFalse(theme.has_icon("computer-symbolic"))
        theme.add_search_path(os.path.join(os.environ["EPHEMERAL_DESKTOP_SHARE"], "icons"))
        for name in ("computer-symbolic", "view-app-grid-symbolic", "object-select-symbolic"):
            self.assertTrue(theme.has_icon(name), name)

    def test_a_warning_shows_on_light_and_dark(self):
        style = Adw.StyleManager.get_default()
        self.addCleanup(style.set_color_scheme, Adw.ColorScheme.DEFAULT)
        for scheme, dark in ((Adw.ColorScheme.FORCE_DARK, True), (Adw.ColorScheme.FORCE_LIGHT, False)):
            style.set_color_scheme(scheme)
            settle(0.3)
            self.assertEqual(self.window.has_css_class("on-dark"), dark)

    def test_narrow(self):
        self.window.set_default_size(360, 500)
        settle(0.5)
        self.assertLessEqual(self.window.get_width(), 480)


class SystemPage(Case):
    def health(self, *checks, **more):
        self.runner.last(fakes.HEALTH).say(fakes.health(*checks, **more))
        settle()

    def test_health(self):
        self.shows("Checking this machine…")
        self.health(
            fakes.check("ok", "fine"),
            fakes.check("failure", "x <b>failed", hint="journalctl", details=["a detail"]),
            fakes.check("skipped", "something"),
            fakes.check("warning", "no snapshot yet", waiting=True),
            complete=False,
        )
        for text in ("1 problem · 1 unclear · limited checks", "x <b>failed", "Problem: journalctl", "something (status: skipped)"):
            self.shows(text)
        self.hides("a detail")
        self.row("x <b>failed").set_expanded(True)
        self.shows("a detail")
        self.shows("Only needs time: no snapshot yet")
        self.shows("1 check passed")
        self.shows("Checks that need your password were left out")
        self.click("Check again")
        self.shows("x <b>failed")
        self.health(fakes.check("failure", "x <b>failed", details=["another detail"]))
        self.shows("another detail")
        self.click("Check again")
        self.health()
        self.shows("Nothing was checked")

    def test_a_failed_read_has_a_retry_and_no_all_clear(self):
        self.runner.last(fakes.HEALTH).say(why="it broke")
        self.shows("Couldn't read it: it broke")
        self.hides("passed")
        self.click("Try again")
        self.runner.last(fakes.HEALTH).say({"version": 9})
        self.shows("version 9")

    def test_files_that_cant_be_read_arent_zero(self):
        for name in ("release", "desktop", "kept.json"):
            os.remove(f"{self.root}/etc/ephemeral/{name}")
        self.window.activate_action("win.refresh", None)
        self.hides("0 places")
        self.shows("couldn't be read")
        self.shows("Couldn't tell when the last snapshot was taken")
        self.go("kept")
        self.shows("kept.json is missing")

    def test_snapshots_and_backups(self):
        now = int(time.time())
        self.write("/run/ephemeral-snapshots/snapshots.json", json.dumps({"version": 1, "count": 3, "last": now, "booted": now - 9000}))
        self.window.activate_action("win.refresh", None)
        self.shows("3 kept on this disk")
        self.runner.last(fakes.BACKUP).say(fakes.path("/etc/ephemeral", backup={"last_result": "exit-code"}))
        self.shows("ended in exit-code")
        self.shows("Last scheduled backup finished 2020-01-02 03:04")
        self.window.activate_action("win.refresh", None)
        self.runner.last(fakes.BACKUP).say(fakes.path("/etc/ephemeral", backup={"configured": False}))
        self.shows("Scheduled backups aren't set up")

    def test_terminal_actions(self):
        page = self.go("system")
        page.path.set_text("notes.txt")
        self.activate("Bring back…")
        self.shows("Start the path with")
        self.assertIsNone(self.dialog())
        page.path.set_text("~/it's; $(touch x)")
        self.activate("Bring back…")
        self.assertIn("/home/alice/it's; $(touch x)", self.dialog().get_body())
        self.respond("cancel")
        self.assertEqual(self.runner.spawned, [])
        self.activate("Bring back…")
        self.respond("go")
        path = actions.encode("/home/alice/it's; $(touch x)")
        self.assertEqual(self.runner.spawned.pop(), ["/bin/ghostty", "-e", "/run", "restore", path])
        self.activate("Update")
        self.respond("cancel")
        self.assertEqual(self.runner.spawned, [])
        self.activate("Update")
        self.respond("go")
        for title in ("Go back…", "All checks", "Open in Terminal"):
            self.activate(title)
        self.assertEqual([argv[3] for argv in self.runner.spawned], ["update", "versions", "checks", "menu"])

    def test_a_held_key_starts_one_reading(self):
        self.runner.last(fakes.APPS).say(fakes.apps())
        for view, argv in (("system", fakes.HEALTH), ("system", fakes.BACKUP), ("apps", fakes.APPS)):
            self.go(view)
            for _ in range(20):
                self.window.activate_action("win.refresh", None)
            self.assertEqual(sum(call.argv == argv and not call.answered and not call.cancelled for call in self.runner.calls), 1, argv)

    def test_a_chosen_name_that_isnt_text(self):
        page = self.go("system")
        page.path.set_text("/etc/before")
        page._chose(os.fsdecode(b"/tmp/caf\xe9"))
        self.shows("isn't valid text")
        self.assertEqual(page.path.get_text(), "")
        page._chose("/tmp/café")
        self.hides("isn't valid text")
        self.assertEqual(page.path.get_text(), "/tmp/café")

    def test_no_terminal_says_what_to_run(self):
        self.runner.fail_spawn = True
        self.activate("All checks")
        self.assertIn("sudo ephemeral doctor", self.dialog().get_body())


class KeptPage(Case):
    def ask(self, path):
        page = self.go("kept")
        page.path.set_text(path)
        self.click("Check", page.asking)
        return page

    def test_the_list(self):
        page = self.go("kept")
        self.shows("Your home folder is kept as a whole")
        self.shows("/etc/machine-id")
        self.shows("modules/hardware.nix")
        page.search.set_text("hardware")
        settle(0.4)
        self.shows("/var/lib/bluetooth")
        self.hides("/etc/machine-id")
        page.search.set_text("nothing like it")
        settle(0.4)
        self.shows("No kept path")
        page.search.set_text("")
        settle(0.4)
        self.click("Check", self.row("/etc/machine-id"))
        self.assertEqual(self.runner.calls[-1].argv, ["ephemeral", "persistence", "export", "/etc/machine-id"])

    def test_the_list_is_only_drawn_anew_when_its_another(self):
        page = self.go("kept")
        before = list(page._groups)
        self.window.activate_action("win.refresh", None)
        settle()
        self.assertEqual(page._groups, before)
        self.write("/etc/ephemeral/kept.json", json.dumps({"entries": [{"kind": "file", "path": "/etc/other"}]}))
        self.window.activate_action("win.refresh", None)
        self.shows("/etc/other")
        self.hides("/etc/machine-id")

    def test_a_path_goes_as_it_was_typed(self):
        for typed, path in (
            ("  ~/Documents/a b's ", "/home/alice/Documents/a b's "),
            ("/home/alice/jump/../note", "/home/alice/jump/../note"),
            (HOSTILE, HOSTILE),
        ):
            self.ask(typed)
            self.assertEqual(self.runner.calls[-1].argv, ["ephemeral", "persistence", "export", path])
        before = len(self.runner.calls)
        for bad, why in (("", "Type a path"), ("-x", "Start the path"), ("~bob/x", "Start the path")):
            self.ask(bad)
            self.shows(why)
        self.assertEqual(len(self.runner.calls), before)

    def test_answers(self):
        self.ask("/a/../b")
        self.shows("Checking the path…")
        self.export(
            "/a/../b",
            answer="/b",
            classification="persistent",
            backup_coverage="included",
            inside_declared="/home",
            declared_in=["modules/<x>.nix"],
        )
        for text in ("/b", "/a/../b leads here", "Survives a reboot: Yes", "In the scheduled backup: Yes", "kept by modules/<x>.nix", "not proof"):
            self.shows(text)
        self.ask("/c")
        self.hides("Survives a reboot: Yes")
        self.export("/c", classification="sideways", backup_coverage="sideways", exists="unknown")
        self.shows("Survives a reboot: Can't tell")
        self.shows("In the scheduled backup: Can't tell")
        self.ask("/d")
        self.export("/d", declared_in=123)
        self.shows("expected form")
        self.click("Try again")
        self.export("/d", classification="mixed", type="directory", kept_inside=["/d/x"], unknown_inside=True)
        self.shows("Kept inside it: /d/x")

    def test_an_answer_never_stands_next_to_another_path(self):
        page = self.ask("/a")
        late = self.runner.calls[-1]
        page.path.set_text("/ab")
        self.assertTrue(late.cancelled)
        late.say(fakes.path("/a", classification="persistent"))
        self.hides("Survives a reboot")
        self.ask("/ab")
        self.export("/ab")
        self.shows("Survives a reboot: No")
        page.path.set_text("/abc")
        self.hides("Survives a reboot")

    def test_a_chosen_name_that_isnt_text(self):
        page = self.ask("/a")
        self.export("/a", classification="persistent")
        page.look(os.fsdecode(b"/tmp/caf\xe9"))
        self.hides("Survives a reboot")
        self.shows("isn't valid text")
        self.assertEqual(page.path.get_text(), "")

    def test_the_answer_is_read_again_with_the_page(self):
        self.ask("/a")
        self.export("/a", classification="persistent")
        self.window.activate_action("win.refresh", None)
        self.hides("Survives a reboot: Yes")
        self.export("/a")
        self.shows("Survives a reboot: No")
        self.app.store.handed_off = True
        self.app.store.returned()
        self.hides("Survives a reboot")
        self.export("/a", classification="persistent")
        self.shows("Survives a reboot: Yes")

    def test_coming_back_asks_again_even_while_its_asked(self):
        export = ["ephemeral", "persistence", "export", "/a"]
        self.ask("/a")
        old = self.runner.last(export)
        self.app.store.handed_off = True
        scans = self.runner.count(fakes.LOST)
        for times in (2, 3):
            # quickly out of the window and in again
            self.app.store.returned()
            self.assertEqual(self.runner.count(export), times)
            self.assertTrue(old.cancelled)
            old.say(fakes.path("/a", classification="persistent"))
            self.hides("Survives a reboot")
            old = self.runner.last(export)
        for _ in range(30):
            self.window.activate_action("win.refresh", None)
        self.assertEqual(self.runner.count(export), 3)
        self.export("/a")
        self.shows("Survives a reboot: No")
        self.assertEqual(self.runner.count(fakes.LOST), scans)
        # typing drops the question, and coming back doesn't bring it up again
        self.window.activate_action("win.refresh", None)
        asked = self.runner.count(export)
        self.pages["kept"].path.set_text("/ab")
        self.app.store.returned()
        self.assertTrue(self.runner.last(export).cancelled)
        self.assertEqual(self.runner.count(export), asked)
        self.hides("Survives a reboot")

    def test_a_question_goes_with_the_window(self):
        self.ask("/a")
        asked = self.runner.last(["ephemeral", "persistence", "export", "/a"])
        self.app.store.handed_off = True
        self.window.close()
        settle()
        self.assertTrue(asked.cancelled)
        before = len(self.runner.calls)
        self.app.store.returned()
        self.assertNotIn(asked.argv, [call.argv for call in self.runner.calls[before:]])


class WipedPage(Case):
    def look(self, *paths, **more):
        page = self.go("lost")
        if self.runner.count(fakes.LOST) == 0:
            self.click("Look Now")
        self.runner.last(fakes.LOST).say(fakes.lost(paths, **more))
        settle(0.2)
        return page

    def press(self, page, name):
        settle()
        for i in range(page.tree.get_n_items()):
            item = page.tree.get_row(i).get_item()
            if name in (getattr(item, "path", None), getattr(item, "name", None)):
                page.list.emit("activate", i)
                settle(0.2)
                return
        self.fail(name)

    def listed(self, page):
        items = [page.tree.get_row(i).get_item() for i in range(page.tree.get_n_items())]
        return [getattr(item, "path", None) or item.name for item in items]

    def test_groups_search_and_what_the_system_makes_again(self):
        page = self.look("/etc/a", "/var/lib/x/y/z", "/etc/passwd", rebuilt=["/etc/passwd"], complete=False)
        self.shows("2 to look at, from a partial scan")
        self.shows("only root can read weren't searched")
        self.assertEqual(self.listed(page), ["/etc", "/etc/a", "/var/lib/x", "/var/lib/x/y/z"])
        page.toggle.set_active(True)
        self.assertEqual(self.listed(page)[:3], ["/etc", "/etc/a", "/etc/passwd"])
        self.press(page, "/etc")
        self.assertEqual(self.listed(page), ["/etc", "/var/lib/x", "/var/lib/x/y/z"])
        self.click("Refresh")
        self.click("Refresh")
        self.assertEqual(self.runner.count(fakes.LOST), 2)
        self.runner.last(fakes.LOST).say(fakes.lost(["/etc/a", "/etc/passwd"], ["/etc/passwd"]))
        settle()
        self.assertEqual(self.listed(page), ["/etc"])
        page.search.set_text("passw")
        settle(0.4)
        self.assertEqual(self.listed(page), ["/etc", "/etc/passwd"])
        page.search.set_text("nope")
        settle(0.4)
        self.shows("No path matches that")

    def test_none_failed_and_more_than_are_listed(self):
        page = self.look()
        self.shows("Nothing to look at.")
        self.click("Refresh")
        self.runner.last(fakes.LOST).say(why="it broke")
        self.shows("Couldn't read it: it broke")
        self.hides("Nothing to look at")
        self.click("Try again")
        self.runner.last(fakes.LOST).say(fakes.lost(["/etc/a"], total=9000, rebuilt_total=1000))
        self.shows("8000 to look at")
        self.shows("Only 1 of the 9000 files found are listed")
        self.assertFalse(page.toggle.get_visible())

    def test_names_and_what_couldnt_be_read(self):
        page = self.look("/etc/foo", "/etc/foo\nbar", "/etc/end ", total=5, unlisted=2, complete=False, incomplete="error")
        self.shows("5 to look at, from a partial scan")
        self.shows("2 files have a name that isn't text")
        self.shows("Something couldn't be read")
        self.hides("weren't searched")
        self.hides("files found are listed")
        self.assertEqual(self.listed(page), ["/etc", "/etc/end ", "/etc/foo", "/etc/foo\nbar"])
        self.shows("/etc/foo␊bar")
        self.press(page, "/etc/foo\nbar")
        self.assertEqual(self.runner.calls[-1].argv[3], "/etc/foo\nbar")
        before = len(self.runner.calls)
        self.click("Show in Kept", self.dialog())
        settle(0.3)
        self.shows("line break")
        self.assertEqual(len(self.runner.calls), before)

    def test_thousands_dont_hold_it_up(self):
        paths = [f"/var/lib/many/{i:04}/{'x' * 200}" for i in range(2000)]
        started = time.monotonic()
        page = self.look(*paths)
        self.press(page, "/var/lib/many")
        self.assertEqual(page.tree.get_n_items(), 2001)
        # only what fits the window is drawn
        self.assertLess(sum(isinstance(one, Gtk.TreeExpander) for one in walk(page.list)), 400)
        self.assertLess(time.monotonic() - started, 10)

    def test_the_entry_is_the_commands_and_only_copied(self):
        page = self.look("/var/lib/db/data")
        self.press(page, "/var/lib/db/data")
        dialog = self.dialog()
        self.hides("Copy", dialog)
        entry = '{\n  file = "/var/lib/db/data";\n  user = "db";\n}'
        self.export("/var/lib/db/data", keep={"list": "files", "entry": entry, "folder": "/var/lib/db"})
        self.shows(entry, dialog)
        self.shows("Add this to files in", dialog)
        self.click("Copy", dialog)
        self.assertEqual(self.pasted(), entry)
        self.click("Its whole folder", dialog)
        self.export("/var/lib/db", type="directory", keep={"list": "directories", "entry": '"/var/lib/db"', "folder": None})
        self.shows("keeps everything in /var/lib/db", dialog)
        self.click("Only this path", dialog)
        self.export("/var/lib/db/data", keep={"refusal": "owner"})
        self.shows("Its owner or group no longer exists", dialog)
        self.assertEqual((self.runner.writes(), self.runner.spawned), ([], []))
        self.click("Show in Kept", dialog)
        settle(0.5)
        self.assertEqual(self.pages["kept"].path.get_text(), "/var/lib/db/data")

    def pasted(self):
        said, loop = [], GLib.MainLoop()
        self.window.get_clipboard().read_text_async(None, lambda board, result: (said.append(board.read_text_finish(result)), loop.quit()))
        GLib.timeout_add_seconds(5, loop.quit)
        loop.run()
        return said[0] if said else None

    def test_no_entry_for_what_isnt_known(self):
        page = self.look("/etc/a")
        self.press(page, "/etc/a")
        self.export("/etc/a", classification="sideways")
        self.shows("can't be told, so there's no entry", self.dialog())
        self.hides("Copy", self.dialog())

    def test_the_last_boot_and_the_full_scan(self):
        self.go("lost")
        self.hides("View previous boot")
        self.runner.last(fakes.HEALTH).say(fakes.health(previous_root_until="2020-01-02T03:04:05+00:00"))
        self.shows("or about 2020-01-02 03:04")
        self.activate("View previous boot")
        self.activate("Full scan")
        self.assertEqual([argv[3] for argv in self.runner.spawned], ["previous", "scan"])


class AppsPage(Case):
    def show_all(self, *apps, **more):
        page = self.go("apps")
        self.list(*apps, **more)
        page.tabs.set_active_name("all")
        settle()
        return page

    def test_states_filters_and_search(self):
        page = self.go("apps")
        self.shows("Reading the app list…")
        self.list(
            fakes.app("one", picked=True, state="installed", warn="w"),
            fakes.app("two", picked=True, state="add", unfree=True),
            fakes.app("three", state="remove"),
            fakes.app("four", picked=True, state="download", flatpak=True),
            fakes.app("five", flatpak=True, flatpak_installed=True, warn="<b>careful"),
            fakes.app("six", picked=True, state="queued"),
            desktop="plasma",
        )
        self.shows("Pending (3)")
        self.shows("3 changes wait for a rebuild. Change the desktop from gnome to plasma")
        self.shows("ONE")
        self.shows("can't tell if it's installed")
        self.hides("FIVE")
        page.tabs.set_active_name("pending")
        self.hides("ONE")
        for text in ("added at the next rebuild · unfree", "removed at the next rebuild", "didn't download", "from Flathub"):
            self.shows(text)
        page.search.set_text("about fiv")
        settle(0.4)
        self.shows("installed, but not from your picks · from Flathub · has a warning")
        self.shows("Searching every app")
        page.search.set_text("nope")
        settle(0.4)
        self.shows("No app matches that")

    def test_add_undo_and_the_focus_stays(self):
        page = self.show_all(fakes.app("one"), fakes.app("two"))
        button = self.button("Add", nth=1)
        button.grab_focus()
        self.click("Add", nth=1)
        self.assertEqual(self.runner.writes(), [["ephemeral", "apps", "add", "two"]])
        self.assertIs(self.window.get_focus(), button)
        self.shows("Saving…")
        self.click("Add", nth=1)
        self.assertEqual(len(self.runner.writes()), 1)
        self.runner.last(["ephemeral", "apps", "add", "two"]).say()
        self.list(fakes.app("one"), fakes.app("two", picked=True, state="add"))
        self.assertIs(self.button("Undo"), button)
        self.assertIs(page.rows["two"].act, button)
        self.assertIs(self.window.get_focus(), button)
        self.click("Undo")
        self.assertEqual(self.runner.writes()[-1], ["ephemeral", "apps", "remove", "two"])

    def test_a_warning_is_read_first(self):
        self.show_all(fakes.app("one", warn="<b>careful</b> now"))
        self.click("Add")
        self.assertEqual(self.dialog().get_body(), "<b>careful</b> now")
        self.respond("cancel")
        self.assertEqual(self.runner.writes(), [])
        self.click("Add")
        self.respond("go")
        self.assertEqual(self.runner.writes(), [["ephemeral", "apps", "add", "--yes", "one"]])

    def test_a_failed_change_is_on_its_row(self):
        self.show_all(fakes.app("one"))
        self.click("Add")
        self.runner.last(["ephemeral", "apps", "add", "one"]).say(why="another command is changing it")
        self.list(fakes.app("one"))
        self.shows("ONE wasn't changed: another command is changing it")
        self.click("Try in a terminal")
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "add", actions.encode("one")]])

    def test_no_flake_leaves_the_rest_working(self):
        self.go("apps")
        self.runner.last(fakes.APPS).say(why="no flake at /persist/etc/nixos")
        self.shows("no flake at /persist/etc/nixos")
        self.hides("Review…")
        self.go("kept")
        self.shows("/etc/machine-id")
        self.go("apps")
        self.click("Try again")
        self.list(fakes.app("one", picked=True, state="installed"))
        self.shows("ONE")

    def test_review_and_apply(self):
        self.show_all(fakes.app("one"), fakes.app("two", picked=True, state="add"))
        stale = self.button("Review…")
        self.click("Add")
        for _ in range(2):
            self.assertFalse(stale.is_sensitive())
            stale.emit("clicked")
            self.assertIsNone(self.dialog())
            if self.runner.last(["ephemeral", "apps", "add", "one"]).answered:
                break
            self.runner.last(["ephemeral", "apps", "add", "one"]).say()
        now = (fakes.app("one", picked=True, state="add"), fakes.app("two", picked=True, state="add"))
        self.list(*now)
        self.click("Review…")
        dialog = self.dialog()
        self.shows("Add 2 apps", dialog)
        self.shows("ONE", dialog)
        apply = self.button("Apply", dialog)
        # pressed twice, and once more by whatever still has the button
        for _ in range(3):
            apply.emit("clicked")
        self.assertEqual(self.runner.spawned, [])
        self.list(*now)
        apply.emit("clicked")
        settle(0.5)
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])
        self.assertIsNone(self.dialog())

    def test_a_list_that_changed_is_reviewed_again(self):
        self.show_all(fakes.app("one", picked=True, state="add"), fakes.app("two", state="available"))
        self.click("Review…")
        dialog = self.dialog()
        self.click("Apply", dialog)
        self.list(fakes.app("one", picked=True, state="add"), fakes.app("two", picked=True, state="add"))
        self.assertEqual(self.runner.spawned, [])
        settle(0.5)
        self.shows("This changed since you looked", dialog)
        self.shows("TWO", dialog)
        self.click("Apply", dialog)
        self.runner.last(fakes.APPS).say(why="broken")
        settle()
        self.assertEqual(self.runner.spawned, [])
        self.assertFalse(self.button("Apply", dialog).is_sensitive())

    def test_apply_survives_another_reading(self):
        now = fakes.app("one", picked=True, state="add")
        self.show_all(now)
        self.click("Review…")
        self.click("Apply", self.dialog())
        first = self.runner.last(fakes.APPS)
        # as coming back to the window after a terminal does
        self.app.store.load_apps()
        first.say(fakes.apps(now))
        self.assertEqual(self.runner.spawned, [])
        self.list(now)
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])

    def test_a_closed_review_opens_nothing(self):
        now = fakes.app("one", picked=True, state="add")
        self.show_all(now)
        self.click("Review…")
        self.click("Apply", self.dialog())
        self.dialog().close()
        settle(0.5)
        self.assertIsNone(self.dialog())
        self.click("Review…")
        self.list(now)
        self.assertEqual(self.runner.spawned, [])
        self.click("Review…")
        self.click("Apply", self.dialog())
        self.list(now)
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])

    def test_a_review_says_why_it_cant_go_on(self):
        now = fakes.app("one", picked=True, state="add")
        self.show_all(now)
        self.click("Review…")
        dialog = self.dialog()
        self.click("Apply", dialog)
        self.runner.last(fakes.APPS).say(why="it broke")
        settle(0.5)
        self.shows("Couldn't read it: it broke", dialog)
        self.click("Try again", dialog)
        self.list(now)
        self.assertFalse(dialog.changed.get_revealed())
        self.assertEqual(self.runner.spawned, [])
        self.assertTrue(self.button("Apply", dialog).is_sensitive())

    def test_nothing_left_to_apply(self):
        one = fakes.app("one", picked=True, state="add")
        done = fakes.app("one", picked=True, state="installed")
        self.show_all(one)
        self.click("Review…")
        dialog = self.dialog()
        self.click("Apply", dialog)
        self.list(done)
        settle(0.5)
        self.assertFalse(dialog.apply.is_sensitive())
        for _ in range(2):
            self.app.store.load_apps()
            self.assertFalse(dialog.apply.is_sensitive())
            self.list(done)
            self.assertFalse(dialog.apply.is_sensitive())
            dialog.apply.emit("clicked")
        self.app.store.load_apps()
        self.runner.last(fakes.APPS).say(why="it broke")
        self.click("Try again", dialog)
        self.list(done)
        self.assertFalse(dialog.apply.is_sensitive())
        self.assertEqual(self.runner.spawned, [])
        # only the desktop changes, which is something to apply
        self.app.store.load_apps()
        self.list(done, desktop="plasma")
        self.assertTrue(dialog.apply.is_sensitive())
        self.click("Apply", dialog)
        self.list(done, desktop="plasma")
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])

    def test_one_review_opens_one_terminal(self):
        one = fakes.app("one", picked=True, state="add")
        self.show_all(one)
        self.click("Review…")
        dialog = self.dialog()
        apply = self.button("Apply", dialog)
        # still there, as it is while the closing is animated
        dialog.close = lambda: None
        apply.emit("clicked")
        apply.emit("clicked")
        self.list(one)
        self.app.store.load_apps()
        self.list(one)
        self.assertFalse(apply.is_sensitive())
        apply.emit("clicked")
        self.list_again(one)
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "/run", "apply"]])
        del dialog.close

    def list_again(self, *apps):
        """Answers a reading that's still open, if there is one."""
        if not self.runner.last(fakes.APPS).answered:
            self.list(*apps)

    def test_every_change_is_in_the_review(self):
        self.show_all(*(fakes.app(f"app{i:03}", picked=True, state="add") for i in range(300)))
        self.click("Review…")
        said = self.texts(self.dialog())
        self.assertEqual(sum(text.startswith("APP") for text in said), 300)


if __name__ == "__main__":
    unittest.main()
