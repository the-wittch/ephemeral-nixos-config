"""The System page: this machine in a few lines, its health, snapshots and backups."""

import time

from . import model
from .widgets import Adw, GLib, Group, Gtk, button, choose, confirm, expander, label, opens_terminal, row

DESKTOPS = {"gnome": "GNOME", "plasma": "Plasma", "niri": "niri", "umbriel": "Umbriel"}
_AROUND = {"margin_top": 12, "margin_bottom": 12, "margin_start": 12, "margin_end": 12}


class SystemPage(Adw.PreferencesPage):
    def __init__(self, store, go):
        super().__init__()
        self.store, self.tr, self._go = store, store.tr, go
        tr = self.tr
        self.health = Group(tr("app.system.machine"))
        self.again = button("", self._again, "flat", icon_name="view-refresh-symbolic", tooltip=tr("health.refresh"))
        self.health.set_header_suffix(self.again)
        self.open_checks = set()
        self.machine = Group(tr("app.system.reboot"))
        self.saved = Group(tr("snapshots.title"))
        self.restore = Group(tr("app.restore.title"), tr("snapshots.explain"))
        self.path = Adw.EntryRow(title=tr("app.restore.path"), use_markup=False)
        self.path.connect("entry-activated", lambda _entry: self._restore())
        self.path.connect("changed", lambda _entry: self.problem.set_visible(False))
        for folder, icon in ((False, "text-x-generic-symbolic"), (True, "folder-symbolic")):
            self.path.add_suffix(
                button(
                    "",
                    lambda folder=folder: choose(self, folder, store.home, self._chose),
                    "flat",
                    icon_name=icon,
                    tooltip=tr("app.path.choose_folder" if folder else "app.path.choose_file"),
                )
            )
        self.problem = row("", kind="bad", visible=False)
        bring = Adw.ButtonRow(title=tr("snapshots.restore"), end_icon_name="utilities-terminal-symbolic")
        bring.connect("activated", lambda _row: self._restore())
        self.restore.fill([self.path, self.problem, bring])
        self.problem.set_visible(False)
        self.terminal = Group(tr("app.terminal.title"), tr("terminal.actions"))
        self.terminal.fill(
            [
                opens_terminal(tr("system.update"), tr("app.terminal.update"), self._update),
                opens_terminal(tr("system.list"), tr("app.terminal.versions"), lambda: store.open("versions")),
                opens_terminal(tr("system.all_checks"), tr("app.terminal.checks"), lambda: store.open("checks")),
                opens_terminal(tr("app.terminal.menu"), tr("app.terminal.menu_about"), lambda: store.open("menu")),
            ]
        )
        for group in (self.health, self.machine, self.saved, self.restore, self.terminal):
            self.add(group)
        for name in ("files", "lost", "apps"):
            store.on(name, self._show_machine)
        store.on("health", self._show_health)
        for name in ("files", "backup"):
            store.on(name, self._show_saved)
        self._show_machine()
        self._show_health()
        self._show_saved()

    def find(self):
        self.path.grab_focus()

    def _again(self):
        if not self.store.health.loading:
            self.store.load_health()

    def _update(self):
        tr = self.tr
        confirm(self, tr("app.update.heading"), tr("app.update.body"), (tr("apps.cancel"), tr("system.update")), lambda: self.store.open("update"))

    def _chose(self, path):
        good = model.is_text(path)
        self.path.set_text(path if good else "")
        if not good:
            self._refuse("path.encoding")

    def _refuse(self, why):
        self.problem.set_title(self.tr(why))
        self.problem.set_visible(True)
        self.path.grab_focus()

    def _restore(self):
        tr = self.tr
        path, why = model.typed_path(self.path.get_text(), self.store.home)
        if why:
            self._refuse(why)
            return
        confirm(
            self,
            tr("app.restore.heading"),
            tr("app.restore.body", path=model.shown(path)),
            (tr("apps.cancel"), tr("snapshots.restore")),
            lambda: self.store.open("restore", path),
        )

    def _fact(self, title, value, view=None, about=""):
        made = row(title, about)
        said = Gtk.Label(label=value, wrap=True, xalign=1, justify=Gtk.Justification.RIGHT, natural_wrap_mode=Gtk.NaturalWrapMode.NONE)
        said.add_css_class("dim-label")
        made.add_suffix(said)
        if view:
            made.set_activatable(True)
            made.add_suffix(Gtk.Image(icon_name="go-next-symbolic", accessible_role=Gtk.AccessibleRole.PRESENTATION))
            made.connect("activated", lambda _row: self._go(view))
        return made

    def _show_machine(self):
        store, tr = self.store, self.tr
        unread = tr("system.unreadable")
        kept, lost, picks = store.kept, store.lost, store.picks
        if kept is None:
            places = unread
        else:
            places = tr("system.kept_value" if kept.home else "system.kept_value_only", count=len(kept.entries))
        if lost.loading:
            wiped = tr("system.reading")
        elif lost.error:
            wiped = unread
        elif lost.data:
            count = lost.data.total - lost.data.rebuilt_total
            wiped = tr("system.lost_value" if lost.data.complete else "system.lost_partial", count=count)
        else:
            wiped = tr("system.lost_unread")
        self.health.set_description(
            GLib.markup_escape_text(
                tr("app.system.running", release=store.release or unread, desktop=DESKTOPS.get(store.desktop, store.desktop) or unread)
            )
        )
        self.machine.fill(
            [
                self._fact(tr("system.kept"), places, "kept", tr("app.system.kept_about")),
                self._fact(tr("system.lost"), wiped, "lost", tr("app.system.lost_about")),
                self._fact(tr("system.apps"), self._apps(picks, unread), "apps", tr("app.system.apps_about")),
            ]
        )

    def _apps(self, picks, unread):
        tr = self.tr
        if picks.data is None:
            return tr("system.reading") if picks.loading else unread
        apps = picks.data.apps
        unknown = sum(app.picked and app.state == "unknown" for app in apps)
        installed = sum(app.installed and app.state != "unknown" for app in apps)
        pending = sum(app.pending for app in apps)
        text = tr("system.apps_unknown", count=unknown) if unknown else str(installed)
        return tr("system.apps_pending", count=text, pending=pending) if pending else text

    def _show_health(self):
        tr, health = self.tr, self.store.health
        if health.data is None:
            if health.loading or not health.error:
                self.health.fill([row(tr("health.loading"), kind="waiting")])
            else:
                failed = row(tr("error.prefix", error=health.error), kind="bad", selectable=True)
                failed.add_suffix(button(tr("error.again"), self._again))
                self.health.fill([failed])
            return
        checks = health.data.sorted()
        words = [tr("health.count_" + kind, count=len(checks[kind])) for kind in ("failure", "warning", "unknown") if checks[kind]]
        good = not words and bool(checks["ok"])
        if good:
            words.append(tr("health.count_ok", count=len(checks["ok"])))
        elif not words:
            words.append(tr("health.count_none"))
        if not health.data.complete:
            words.append(tr("health.limited"))
        read = tr("health.loading") if health.loading else tr("health.checked", when=time.strftime("%H:%M", health.at))
        rows = [row(" · ".join(words), read, "bad" if checks["failure"] else "good" if good else "warning")]
        for kind, look in (("failure", "bad"), ("warning", "warning"), ("unknown", "unclear")):
            for check in checks[kind]:
                text = check.message
                if kind == "unknown":
                    text = tr("health.unknown_status", message=text, status=model.clean(check.status))
                rows.append(self._check(tr("app.health." + kind), text, check, look))
        for check in checks["waiting"]:
            rows.append(row(tr("health.waiting", message=check.message), kind="waiting", selectable=True))
        if checks["ok"]:
            count = tr("app.health.passed", count=len(checks["ok"]))
            rows.append(self._folds("passed", count, "", "good", [self._check("", check.message, check, None) for check in checks["ok"]]))
        if not health.data.complete:
            skipped = row(tr("app.health.skipped"), tr("health.incomplete"), "about")
            rows.append(skipped)
        self.health.fill(rows)

    def _check(self, kind, text, check, look):
        """What's wrong and what to do about it. Its details are under it, for the ones that have any."""
        brief = ": ".join(part for part in (kind, check.hint) if part)
        if not check.details:
            return row(text, brief, look, selectable=True)
        details = "\n".join([*check.details, *([check.hint] if check.hint else [])])
        return self._folds(check.message, text, brief, look, [Gtk.ListBoxRow(child=label(details, selectable=True, **_AROUND), activatable=False)])

    def _folds(self, key, title, subtitle, look, rows):
        """An expander that stays open while its page is filled in again."""
        made = expander(title, subtitle, look, rows)
        made.set_expanded(key in self.open_checks)
        made.connect("notify::expanded", lambda made, _spec: (self.open_checks.add if made.get_expanded() else self.open_checks.discard)(key))
        return made

    def _show_saved(self):
        tr = self.tr
        word, when = self.store.snapshot_status()
        if word == "last":
            snapshots = row(tr("snapshots.last", when=when, count=self.store.snapshots.count), kind="good")
        else:
            looks = {"unknown": "unclear", "first": "waiting", "none": "bad", "stale": "bad"}
            snapshots = row(tr("snapshots." + word, when=when), kind=looks[word])
        self.saved.fill([snapshots, self._backup()])

    def _backup(self):
        tr, answer = self.tr, self.store.backup
        if answer.data is None:
            if answer.loading or not answer.error:
                return row(tr("backup.loading"), kind="waiting")
            return row(tr("backup.unknown"), answer.error, "unclear")
        backup = answer.data.backup
        last = tr("backup.last", when=model.when(backup.last_success)) if backup.last_success else ""
        if not backup.configured:
            return row(tr("backup.none"), kind="about")
        if backup.last_result and backup.last_result != "success":
            return row(tr("backup.failed", result=model.clean(backup.last_result)), last, "bad")
        # a run that finished isn't a file that can be brought back; only trying one says that
        return row(last or tr("backup.never"), tr("app.backup.proof"), "good" if last else "unclear")
