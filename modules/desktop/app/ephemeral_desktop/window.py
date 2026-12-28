"""The window: four pages, the keys that reach them, and what's said when a terminal won't open."""

from .apps import AppsPage
from .kept import KeptPage
from .system import SystemPage
from .widgets import Adw, Gio, GLib, Gtk, copy
from .wiped import WipedPage

VIEWS = ("system", "kept", "lost", "apps")
_ICONS = {
    "system": "computer-symbolic",
    "kept": "changes-prevent-symbolic",
    "lost": "user-trash-symbolic",
    "apps": "view-app-grid-symbolic",
}
# what the shortcuts window lists; app.py gives each its key
KEYS = (
    ("find", ("<Control>f",)),
    ("find-app", ("<Control>k",)),
    ("refresh", ("<Control>r", "F5")),
    *((f"view::{view}", (f"<Control>{i}",)) for i, view in enumerate(VIEWS, 1)),
    ("shortcuts", ("<Control>question",)),
    ("close", ("<Control>w",)),
)


class Window(Adw.ApplicationWindow):
    def __init__(self, app, store):
        super().__init__(application=app, title="Ephemeral", icon_name="ephemeral", default_width=900, default_height=720)
        self.store, self.tr = store, store.tr
        tr = self.tr
        self.set_size_request(360, 360)
        self.stack = Adw.ViewStack()
        self.pages = {
            "system": SystemPage(store, self.go),
            "kept": KeptPage(store),
            "lost": WipedPage(store, self._look),
            "apps": AppsPage(store),
        }
        for name in VIEWS:
            page = self.stack.add_titled(self.pages[name], name, tr("tab." + name))
            page.set_icon_name(_ICONS[name])
        self.toasts = Adw.ToastOverlay(child=self.stack)

        menu = Gio.Menu()
        for section in (("menu", "find-app"), ("refresh",), ("shortcuts", "about")):
            part = Gio.Menu()
            for name in section:
                part.append(tr("app.menu." + name), "win." + name)
            menu.append_section(None, part)
        header = Adw.HeaderBar(title_widget=Adw.ViewSwitcher(stack=self.stack, policy=Adw.ViewSwitcherPolicy.WIDE))
        header.pack_end(Gtk.MenuButton(icon_name="open-menu-symbolic", menu_model=menu, primary=True, tooltip_text=tr("app.menu.title")))
        narrow = Adw.ViewSwitcherBar(stack=self.stack)
        view = Adw.ToolbarView(content=self.toasts)
        view.add_top_bar(header)
        view.add_bottom_bar(narrow)
        self.set_content(view)
        point = Adw.Breakpoint.new(Adw.BreakpointCondition.parse("max-width: 600sp"))
        point.add_setter(header, "title-widget", Adw.WindowTitle(title="Ephemeral"))
        point.add_setter(narrow, "reveal", True)
        self.add_breakpoint(point)

        for name, act in (
            ("menu", lambda: store.open("menu")),
            ("find", self._find),
            ("find-app", self.find_app),
            ("refresh", lambda: store.refresh(self.stack.get_visible_child_name())),
            ("shortcuts", self._shortcuts),
            ("about", self._about),
            ("close", self.close),
        ):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda _action, _none, act=act: act())
            self.add_action(action)
        goto = Gio.SimpleAction.new("view", GLib.VariantType.new("s"))
        goto.connect("activate", lambda _action, name: self.go(name.get_string()))
        self.add_action(goto)
        store.on("terminal", self._no_terminal)
        Adw.StyleManager.get_default().connect_object("notify::dark", Window._shade, self)
        self.connect("map", lambda _window: self._shade())
        self.connect("notify::is-active", lambda *_: store.returned() if self.is_active() else None)

    def _shade(self, *_):
        """Whether it's drawn dark. The theme can be dark on a desktop that asks for light, so the
        colour of the text says, once the new style is in."""

        def look():
            text = self.get_color()
            dark = text.red + text.green + text.blue > 1.5
            (self.add_css_class if dark else self.remove_css_class)("on-dark")
            return GLib.SOURCE_REMOVE

        GLib.timeout_add(100, look)

    def go(self, view):
        if view in VIEWS:
            self.stack.set_visible_child_name(view)

    def _look(self, path):
        self.go("kept")
        self.pages["kept"].look(path)

    def _find(self):
        self.pages[self.stack.get_visible_child_name()].find()

    def find_app(self, text=None):
        """Apps with the search ready. It only looks: adding one still takes its button."""
        self.go("apps")
        self.pages["apps"].find(text)

    def _no_terminal(self, line):
        """With what to run by hand, as there may be a terminal this doesn't know."""
        tr = self.tr
        dialog = Adw.AlertDialog(heading=tr("error.terminal"), body=tr("app.terminal.none", command=line), body_use_markup=False)
        dialog.add_response("close", tr("close"))
        dialog.add_response("copy", tr("app.terminal.copy"))
        dialog.set_close_response("close")
        dialog.connect("response", lambda _dialog, response: copy(self, line) if response == "copy" else None)
        dialog.present(self)

    def _shortcuts(self):
        tr = self.tr
        dialog = Adw.ShortcutsDialog()
        section = Adw.ShortcutsSection()
        for name, keys in KEYS:
            section.add(Adw.ShortcutsItem(title=tr("app.keys." + name.replace("view::", "")), accelerator=" ".join(keys)))
        dialog.add(section)
        dialog.present(self)

    def _about(self):
        Adw.AboutDialog(
            application_name="Ephemeral",
            application_icon="ephemeral",
            version=self.store.release or "",
            comments=self.tr("app.about"),
            website="https://github.com/the-wittch/ephemeral-nixos-config",
            license_type=Gtk.License.MIT_X11,
        ).present(self)
