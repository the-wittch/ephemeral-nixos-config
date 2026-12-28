"""ephemeral-desktop: starts the app, or brings its window up again.

What it's started with can only choose a page and fill in a search. Nothing here changes anything.
"""

import os
import shutil
import sys

from .runner import Runner
from .store import Store
from .widgets import Adw, Gdk, Gio, GLib, Gtk
from .window import KEYS, VIEWS, Window
from .words import Words

ID = "io.github.the_wittch.Ephemeral"
_SHARE = os.environ.get("EPHEMERAL_DESKTOP_SHARE") or os.path.dirname(os.path.dirname(__file__))


class App(Adw.Application):
    def __init__(self, runner=None, words=None, flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE, **store):
        super().__init__(application_id=ID, flags=flags)
        self.words = words or Words(os.path.join(_SHARE, "words.json"))
        self.runner = runner or Runner(self.words, self.hold, self.release)
        self.store = None
        self._store = store
        self.window = None
        self.add_main_option("view", 0, GLib.OptionFlags.NONE, GLib.OptionArg.STRING, "Page to open", "|".join(VIEWS))
        self.add_main_option("search-apps", 0, GLib.OptionFlags.NONE, GLib.OptionArg.STRING, "Open Apps, looking for this", "TEXT")
        self.connect("startup", self._look)
        for name, keys in KEYS:
            self.set_accels_for_action("win." + name, list(keys))
        self.connect("shutdown", lambda _app: self.runner.stop_reads())

    def _look(self, _app):
        screen = Gdk.Display.get_default()
        Gtk.IconTheme.get_for_display(screen).add_search_path(os.path.join(_SHARE, "icons"))
        style = Gtk.CssProvider()
        style.load_from_path(os.path.join(_SHARE, "style.css"))
        Gtk.StyleContext.add_provider_for_display(screen, style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def do_activate(self):
        if self.window is None:
            # one for as long as the app runs, so a change that is still being saved is known of when
            # the window is closed and opened again
            # a terminal has a PATH of its own, so it gets the whole path of what it runs
            helper = shutil.which("ephemeral-desktop-run") or "ephemeral-desktop-run"
            self.store = self.store or Store(self.runner, self.words, **{"helper": helper, **self._store})
            self.window = Window(self, self.store)
            self.window.connect("close-request", self._closed)
            self.store.start()
        self.window.present()

    def _closed(self, _window):
        self.window = None
        self.runner.stop_reads()
        self.store.closed()
        return False

    def do_command_line(self, line):
        options = line.get_options_dict().end().unpack()
        if len(line.get_arguments()) > 1:
            line.printerr_literal("ephemeral-desktop takes --view and --search-apps, and nothing else\n")
            return 2
        self.activate()
        if options.get("view") in VIEWS:
            self.window.go(options["view"])
        if "search-apps" in options:
            self.window.find_app(options["search-apps"][:200])
        return 0


def main():
    GLib.set_prgname(ID)
    if not shutil.which("ephemeral"):
        print("ephemeral-desktop: the ephemeral command isn't on PATH, so nothing can be read", file=sys.stderr)
    return App().run(sys.argv)


if __name__ == "__main__":
    sys.exit(main())
