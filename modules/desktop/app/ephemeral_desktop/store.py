"""The app's state: asks the commands, keeps their answers, and tells the views. No GTK in here, so
the tests can stand in for the commands. Every rule about the machine is the commands' own."""

import os
import shlex
import time

from . import actions, contracts, model

# reading more paths than this slows the window for nothing; a full scan lists them all
MAX_PATHS = 2000


class Store:
    def __init__(self, runner, words, environ=os.environ, which=None, helper="ephemeral-desktop-run"):
        self.runner, self.tr, self.environ = runner, words, environ
        self._which = {"which": which} if which else {}
        self._helper = helper
        self._root = environ.get("EPHEMERAL_ROOT", "")
        self.home = environ.get("HOME") or os.path.expanduser("~")
        self.health, self.lost, self.backup, self.picks = model.Source(), model.Source(), model.Source(), model.Picks()
        self.release = self.desktop = self.kept = self.snapshots = None
        self.app_errors = {}
        self.handed_off = False
        self._after_apps = None
        self._reading = {}
        self._listeners = {}

    # listeners, by what changed: files, health, lost, backup, apps, kept for what the Kept page
    # asked and whether an answer that's on its way is too old, and terminal for one that failed
    def on(self, name, tell):
        self._listeners.setdefault(name, []).append(tell)
        return tell

    def _tell(self, name, *said):
        for tell in list(self._listeners.get(name, ())):
            tell(*said)

    def _file(self, path):
        try:
            with open(self._root + path, encoding="utf-8") as file:
                return file.read(1 << 22)
        except (OSError, UnicodeDecodeError):
            return None

    def _parsed(self, path, parse):
        text = self._file(path)
        try:
            return parse(text) if text is not None else None
        except (contracts.Unexpected, contracts.Unsupported):
            return None

    def read_files(self):
        """What the system wrote down for everyone; None is what couldn't be read."""
        for name in ("release", "desktop"):
            text = self._file("/etc/ephemeral/" + name)
            setattr(self, name, model.clean(text.split("\n")[0]) or None if text else None)
        self.kept = self._parsed("/etc/ephemeral/kept.json", contracts.parse_kept)
        self.snapshots = self._parsed("/run/ephemeral-snapshots/snapshots.json", contracts.parse_snapshots)
        self._tell("files")

    def snapshot_status(self):
        return model.snapshot_status(self.snapshots, time.time())

    def start(self):
        """At the first opening: nothing that looks through the whole disk, and nothing as root."""
        self.read_files()
        self.load_health()
        self.load_backup()
        self.load_apps()

    def closed(self):
        """The window is gone, and with it whoever listened; what was being read is dropped."""
        self._listeners.clear()
        self._after_apps = None
        self.app_errors.clear()
        self.lost.forget()
        for source in (self.health, self.backup, self.picks):
            source.drop()

    def returned(self):
        """Back in the window after something was opened in a terminal, which may have changed all
        of it. When that ends isn't known, so Refresh is still there for later."""
        if self.handed_off:
            self.read_files()
            self._tell("kept", True)
            self.load_backup()
            if not self.picks.saving:
                self.load_apps()

    def _load(self, name, source, argv, parse, then=None, **more):
        # nobody waits for the one before any more
        if source.loading and self._reading.get(name):
            self._reading[name].cancel()
        token = source.start()

        def done(data, why):
            if source.finish(token, data, why):
                self._tell(name)
                if then:
                    then()

        self._reading[name] = self.runner.read(argv, parse, done, **more)
        self._tell(name)

    def load_health(self):
        self._load("health", self.health, ["ephemeral-doctor", "--json", "--offline"], contracts.parse_health, highest=1)

    def load_backup(self):
        self._load("backup", self.backup, ["ephemeral", "persistence", "export", "/etc/ephemeral"], contracts.parse_path)

    def load_lost(self):
        if not self.lost.loading:
            argv = ["ephemeral-doctor", "lost", "--json", "--limit", str(MAX_PATHS)]
            self._load("lost", self.lost, argv, contracts.parse_lost, timeout=300)

    def load_apps(self):
        def then():
            after, self._after_apps = self._after_apps, None
            if after:
                after()

        self._load("apps", self.picks, ["ephemeral", "apps", "list", "--json"], contracts.parse_apps, then)

    def refresh(self, view):
        """Reads a page again. What's being read already is left to end, as a key that's held down
        asks many times a second."""
        if view in ("system", "kept"):
            self.read_files()
        if view == "system":
            if not self.health.loading:
                self.load_health()
            if not self.backup.loading:
                self.load_backup()
        elif view == "kept":
            self._tell("kept", False)
        elif view == "lost":
            self.load_lost()
        elif view == "apps" and not self.picks.loading:
            self.load_apps()

    def change(self, app, add, warned=False):
        """Adds an app to the picks or takes it out. It only edits apps.json, through the command.
        warned is that its warning was shown and agreed to; without that the command refuses."""
        if self.picks.data is None:
            return
        verb = "add" if add else "remove"
        if self.picks.data.needs_sudo:
            self.open(verb, app.id)
            return
        if not self.picks.change(app.id):
            return
        self.app_errors.pop(app.id, None)

        def done(why):
            if why:
                self.app_errors[app.id] = (why, verb)
            if self.picks.changed(app.id):
                self.load_apps()
            else:
                self._tell("apps")

        yes = ["--yes"] if add and warned else []
        self.runner.write(["ephemeral", "apps", verb, *yes, app.id], done)
        self._tell("apps")

    def apply(self, reviewed, opened, changed):
        """Reads the list once more, and opens the rebuild only when it's still what was reviewed;
        otherwise changed() is told. What another program saves after that reading is in the
        rebuild too: it takes apps.json as it is by then."""
        if not self.picks.current or self.picks.data.plan != reviewed:
            changed()
            return

        def then():
            if self.picks.current and self.picks.data.plan == reviewed:
                self.open("apply")
                opened()
            else:
                changed()

        # the next answer, even when it's to another reading that was started meanwhile
        self._after_apps = then
        self.load_apps()

    def forget_apply(self):
        """The review was closed before the list was read again, so nothing opens."""
        self._after_apps = None

    def open(self, action, value=None):
        """Opens a command in a terminal. That it opened is all that's known of it."""
        argv = actions.handoff(self._helper, action, value, self.environ, **self._which)
        line = shlex.join(actions.command(action, value))
        if argv is None:
            self._tell("terminal", line)
            return False
        self.handed_off = True
        self.runner.spawn(argv, lambda: self._tell("terminal", line))
        return True


class PathCheck:
    """One path being looked at. A new question, or none, drops the answer to the one before."""

    def __init__(self, store, changed):
        self._store, self._changed = store, changed
        self.source = model.Source()
        self.asked = None
        self._job = None

    def clear(self):
        if self._job:
            self._job.cancel()
        self._job = None
        self.asked = None
        self.source.forget()
        self._changed()

    def ask(self, path):
        self.clear()
        self.asked = path
        token = self.source.start()

        def done(data, why):
            if self.source.finish(token, data, why):
                self._job = None
                self._changed()

        self._job = self._store.runner.read(["ephemeral", "persistence", "export", path], contracts.parse_path, done)
        self._changed()

    def again(self, anew=False):
        """Asks the same once more. One that's still being answered is only asked anew when that
        answer could be from before a change."""
        if self.asked and (anew or not self.source.loading):
            self.ask(self.asked)
