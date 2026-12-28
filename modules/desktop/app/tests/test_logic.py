import os
import subprocess
import sys
import tempfile
import time
import unittest

import fakes
from ephemeral_desktop import actions, contracts, model
from ephemeral_desktop.store import PathCheck, Store

AWKWARD = "/home/alice/it's; $(touch x) `y` \"z\" ü -n *\\ "


class Words(unittest.TestCase):
    def test_values_are_put_in_as_they_are(self):
        self.assertEqual(fakes.WORDS("apps.failed", app="{error}", error="b"), "{error} wasn't changed: b")
        self.assertEqual(fakes.WORDS("health.count_failure", count=1), "1 problem")
        self.assertEqual(fakes.WORDS("health.count_failure", count=0), "0 problems")


class Paths(unittest.TestCase):
    def test_typed(self):
        def typed(text):
            return model.typed_path(text, "/home/alice")

        for text, path in (
            ("  ~/Documents/a b's ", "/home/alice/Documents/a b's "),
            ("~", "/home/alice"),
            ("/home/alice/jump/../note", "/home/alice/jump/../note"),
            ("/a//b/.", "/a//b/."),
            ("/~/ü", "/~/ü"),
        ):
            self.assertEqual(typed(text), (path, None))
        for text, why in (("", "empty"), ("  ", "empty"), ("Documents", "relative"), ("-x", "relative"), ("~bob/x", "relative")):
            self.assertEqual(typed(text), (None, "path." + why))
        for text, why in (("/a\nb", "control"), ("/a\0b", "control"), ("/" + "a" * 5000, "long"), ("/a\udcff", "encoding")):
            self.assertEqual(typed(text), (None, "path." + why))
            self.assertTrue(fakes.WORDS("path." + why))

    def test_elsewhere(self):
        self.assertFalse(model.leads_elsewhere("/a/", "/a"))
        self.assertFalse(model.leads_elsewhere("/", "/"))
        self.assertTrue(model.leads_elsewhere("/a/../b", "/b"))

    def test_groups(self):
        self.assertEqual(model.group_of("/var/lib/fwupd/a/b"), "/var/lib/fwupd")
        self.assertEqual(model.group_of("/var/lib/fwupd/c"), "/var/lib/fwupd")
        self.assertEqual(model.group_of("/etc/foo.conf"), "/etc")
        self.assertEqual(model.group_of("/x"), "/")

    def test_shown(self):
        self.assertEqual(model.shown("/a\nb\x7f\u202ec"), "/a␊b␡\ufffdc")
        self.assertEqual(model.clean("one\n\x1b[31merror:\x1b[0m it\tbroke\n"), "one error: it broke")
        self.assertEqual(model.clean("error: no"), "no")
        self.assertEqual(len(model.clean("ü" * 900)), 301)


class Snapshots(unittest.TestCase):
    def test_status(self):
        now = time.time()
        for last, booted, word in (
            (now - 60, now - 9000, "last"),
            (now - 20000, now - 9000, "stale"),
            (now - 20000, now - 600, "last"),
            (0, now - 600, "first"),
            (0, now - 9000, "none"),
        ):
            self.assertEqual(model.snapshot_status(contracts.Snapshots(1, int(last), int(booted)), now)[0], word)
        self.assertEqual(model.snapshot_status(None, now), ("unknown", None))


class Terminal(unittest.TestCase):
    def which(self, *installed):
        return lambda name: name if name.startswith("/") else f"/bin/{name}" if name in installed else None

    def test_only_the_actions_there_are(self):
        self.assertEqual(actions.command("checks"), ["sudo", "ephemeral", "doctor"])
        self.assertEqual(actions.command("restore", AWKWARD), ["ephemeral", "snapshot", "restore", AWKWARD])
        for action, value in (("sh", None), ("restore", None), ("restore", "--help"), ("restore", "/a\nb"), ("add", "--yes"), ("add", "a b"), ("update", "x")):
            with self.assertRaises(ValueError):
                actions.command(action, value)
        self.assertNotIn("--yes", sum(actions.ACTIONS.values(), []))

    def test_each_terminal(self):
        def line(environ, *installed):
            return actions.handoff("/run", "restore", AWKWARD, environ, self.which(*installed))

        word = actions.encode(AWKWARD)
        self.assertRegex(word, r"\Ax[0-9a-f]+\Z")
        self.assertEqual(actions.decode(word), AWKWARD)
        self.assertEqual(line({"TERMINAL": "ghostty"}, "ghostty"), ["/bin/ghostty", "-e", "/run", "restore", word])
        self.assertEqual(line({"TERMINAL": "ptyxis"}, "ptyxis"), ["/bin/ptyxis", "--", "/run", "restore", word])
        self.assertEqual(line({"TERMINAL": "gone"}, "konsole"), ["/bin/konsole", "-e", "/run", "restore", word])
        self.assertEqual(line({"TERMINAL": "sh -c x"}, "foot"), ["/bin/foot", "/run", "restore", word])
        self.assertIsNone(line({}))

    def test_the_command_gets_its_words_whole(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(f"{folder}/ephemeral", "w") as file:
                file.write(f"#!{sys.executable}\nimport sys\nprint(sys.argv[1:])\n")
            os.chmod(f"{folder}/ephemeral", 0o755)
            environ = {**os.environ, "PATH": folder}
            run = [sys.executable, "-m", "ephemeral_desktop.actions"]
            said = subprocess.run([*run, "restore", actions.encode(AWKWARD)], env=environ, input="\n", capture_output=True, text=True)
            self.assertEqual(said.stdout.split("\n")[0], str(["snapshot", "restore", AWKWARD]))
            for bad in ([], ["sh"], ["restore", "/etc"], ["restore", "x2d"], ["update", "x2f"], ["update", "x", "y"], ["--open", "update"]):
                said = subprocess.run([*run, *bad], env=environ, input="\n", capture_output=True, text=True)
                self.assertEqual((said.returncode, said.stdout), (2, ""), bad)


class State(unittest.TestCase):
    def setUp(self):
        self.runner = fakes.Runner()
        environ = {"HOME": "/home/alice", "EPHEMERAL_ROOT": "/nonexistent", "TERMINAL": "ghostty"}
        self.store = Store(self.runner, fakes.WORDS, environ, lambda name: "/bin/" + name)
        self.changed = 0

    def listed(self, *apps, **more):
        self.runner.last(fakes.APPS).say(fakes.apps(*apps, **more))

    def app(self, name):
        return next(app for app in self.store.picks.data.apps if app.id == name)

    def apply(self):
        self.store.apply(self.store.picks.data.plan, lambda: None, self.count)

    def count(self):
        self.changed += 1

    def test_a_first_opening_looks_through_nothing_and_asks_for_no_password(self):
        self.store.start()
        self.assertCountEqual([call.argv for call in self.runner.calls], [fakes.HEALTH, fakes.BACKUP, fakes.APPS])
        self.assertEqual(self.runner.spawned, [])
        self.assertIsNone(self.store.kept)

    def test_an_answer_thats_late_is_dropped(self):
        self.store.load_health()
        first = self.runner.last(fakes.HEALTH)
        self.store.load_health()
        self.runner.last(fakes.HEALTH).say(fakes.health(fakes.check("ok", "new")))
        first.say(fakes.health(fakes.check("failure", "old")))
        self.assertEqual(self.store.health.data.checks[0].message, "new")

    def test_a_read_that_fails_isnt_an_empty_answer(self):
        self.store.load_apps()
        self.runner.last(fakes.APPS).say(why="no flake at /x")
        self.assertIsNone(self.store.picks.data)
        self.assertEqual(self.store.picks.error, "no flake at /x")
        self.assertFalse(self.store.picks.current)

    def test_apply_waits_for_the_change_and_for_the_list_that_has_it(self):
        self.store.load_apps()
        self.listed(fakes.app("one"), fakes.app("two", picked=True, state="add"))
        self.assertTrue(self.store.picks.current)
        self.store.change(self.app("one"), True)
        self.assertFalse(self.store.picks.current)
        self.apply()
        self.runner.last(["ephemeral", "apps", "add", "one"]).say()
        self.assertFalse(self.store.picks.current)
        self.apply()
        self.assertEqual((self.changed, self.runner.spawned), (2, []))
        self.listed(fakes.app("one", picked=True, state="add"), fakes.app("two", picked=True, state="add"))
        self.assertTrue(self.store.picks.current)
        self.apply()
        self.assertEqual(self.runner.spawned, [])
        # it's read once more, and still what was reviewed
        self.listed(fakes.app("one", picked=True, state="add"), fakes.app("two", picked=True, state="add"))
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "ephemeral-desktop-run", "apply"]])

    def test_apply_stops_when_the_list_is_another_one_by_then(self):
        self.store.load_apps()
        self.listed(fakes.app("two", picked=True, state="add"))
        for more in ({"state": "installed", "picked": True}, None):
            self.apply()
            if more:
                self.listed(fakes.app("two", **more))
            else:
                self.runner.last(fakes.APPS).say(why="broken")
        self.assertEqual((self.changed, self.runner.spawned), (2, []))

    def test_changes_side_by_side(self):
        self.store.load_apps()
        self.listed(fakes.app("one"), fakes.app("two"))
        self.store.change(self.app("one"), True)
        self.store.change(self.app("two"), True)
        self.store.change(self.app("two"), True)
        self.assertEqual(len(self.runner.writes()), 2)
        reads = self.runner.count(fakes.APPS)
        self.runner.last(["ephemeral", "apps", "add", "two"]).say()
        self.assertEqual(self.runner.count(fakes.APPS), reads)
        self.runner.last(["ephemeral", "apps", "add", "one"]).say()
        self.assertEqual(self.runner.count(fakes.APPS), reads + 1)
        # a change while that list is read
        early = self.runner.last(fakes.APPS)
        self.store.change(self.app("one"), True)
        early.say(fakes.apps(fakes.app("one"), fakes.app("two")))
        self.assertFalse(self.store.picks.current)

    def test_a_change_that_fails_says_why_and_isnt_run_again(self):
        self.store.load_apps()
        self.listed(fakes.app("one", warn="careful"))
        self.store.change(self.app("one"), True)
        self.assertEqual(self.runner.writes(), [["ephemeral", "apps", "add", "one"]])
        self.runner.last(["ephemeral", "apps", "add", "one"]).say(why="it has a warning")
        self.assertEqual(self.store.app_errors["one"], ("it has a warning", "add"))
        self.assertFalse(self.store.picks.current)
        self.listed(fakes.app("one", warn="careful"))
        self.store.change(self.app("one"), True, warned=True)
        self.assertEqual(self.runner.writes()[1:], [["ephemeral", "apps", "add", "--yes", "one"]])

    def test_picks_that_belong_to_root_change_in_a_terminal(self):
        self.store.load_apps()
        self.listed(fakes.app("one", warn="careful"), needs_sudo=True)
        self.store.change(self.app("one"), True, warned=True)
        self.assertEqual(self.runner.writes(), [])
        self.assertEqual(self.runner.spawned, [["/bin/ghostty", "-e", "ephemeral-desktop-run", "add", actions.encode("one")]])
        # that it opened says nothing about the change, so the list is read when the window is back
        reads = self.runner.count(fakes.APPS)
        self.store.returned()
        self.assertEqual(self.runner.count(fakes.APPS), reads + 1)

    def test_a_change_thats_running_is_known_after_the_window_closes(self):
        self.store.load_apps()
        self.listed(fakes.app("one"))
        self.store.change(self.app("one"), True)
        self.store.load_lost()
        self.runner.stop_reads()
        self.store.closed()
        self.store.start()
        self.listed(fakes.app("one"))
        self.assertFalse(self.store.picks.current)
        self.runner.last(["ephemeral", "apps", "add", "one"]).say()
        self.assertFalse(self.store.picks.current)
        self.listed(fakes.app("one", picked=True, state="add"))
        self.assertTrue(self.store.picks.current)
        self.store.load_lost()
        self.assertEqual(self.runner.count(fakes.LOST), 2)

    def test_no_terminal(self):
        said = []
        self.store.on("terminal", said.append)
        self.runner.fail_spawn = True
        self.store.open("update")
        self.store._which = {"which": lambda name: None}
        self.store.open("restore", "/a b")
        self.assertEqual(said, ["ephemeral update", "ephemeral snapshot restore '/a b'"])

    def test_a_path_that_was_asked_before_answers_nothing(self):
        seen = []
        check = PathCheck(self.store, lambda: seen.append(check.source.data and check.source.data.facts.path))
        check.ask("/a")
        first = self.runner.calls[-1]
        check.ask("/b")
        self.assertTrue(first.cancelled)
        first.cancelled = False
        first.say(fakes.path("/a"))
        self.assertIsNone(check.source.data)
        self.runner.calls[-1].say(fakes.path("/b"))
        self.assertEqual(check.source.data.facts.path, "/b")
        check.clear()
        self.assertIsNone(check.source.data)
        self.assertNotIn("/a", seen)
