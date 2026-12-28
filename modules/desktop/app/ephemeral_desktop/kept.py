"""The Kept page: checks one path, and lists what the config keeps."""

from . import model
from .answers import answer_rows
from .store import PathCheck
from .widgets import Adw, Group, Gtk, announce, button, choose, copy, expander, opens_terminal, row, search


class KeptPage(Adw.PreferencesPage):
    def __init__(self, store):
        super().__init__()
        self.store, self.tr = store, store.tr
        tr = self.tr
        self.check = PathCheck(store, self._answered)
        self.asking = Group(tr("app.check.title"), tr("app.check.about"))
        self.path = Adw.EntryRow(title=tr("check.placeholder"), use_markup=False)
        self.path.connect("entry-activated", lambda _entry: self._ask())
        self.path.connect("changed", self._typed)
        for folder, icon in ((False, "text-x-generic-symbolic"), (True, "folder-symbolic")):
            self.path.add_suffix(
                button(
                    "",
                    lambda folder=folder: choose(self, folder, store.home, self.look),
                    "flat",
                    icon_name=icon,
                    tooltip=tr("app.path.choose_folder" if folder else "app.path.choose_file"),
                )
            )
        self.path.add_suffix(button(tr("check.button"), self._ask, "suggested-action"))
        self.asking.fill([self.path])
        self.answer = Group()
        self.answer.set_visible(False)
        self.about = Group(tr("app.kept.title"))
        self.search = search(tr("kept.search"), self._show)
        # apart from what is filled in anew, so typing in it goes on
        self.finder = Group(description=tr("kept.explain"))
        self.finder.fill([Gtk.ListBoxRow(child=self.search, activatable=False, focusable=False)])
        self.more = Group()
        self.more.fill([opens_terminal(tr("kept.explore"), tr("app.terminal.explore"), lambda: store.open("explore"))])
        for group in (self.asking, self.answer, self.about, self.finder, self.more):
            self.add(group)
        self._groups, self._closed, self._drawn = [], set(), None
        store.on("files", self._read)
        store.on("kept", self.check.again)
        self._show()

    def find(self):
        self.search.grab_focus()

    def look(self, path):
        """Checks a path from elsewhere in the app."""
        good = model.is_text(path)
        self.path.set_text(path if good else "")
        if good:
            self._ask()
        else:
            self._refuse("path.encoding")

    def _typed(self, _entry):
        # an answer to what was typed before would look like one to this
        self.check.clear()

    def _ask(self):
        path, why = model.typed_path(self.path.get_text(), self.store.home)
        if why:
            self._refuse(why)
            return
        self.check.ask(path)

    def _refuse(self, why):
        self.check.clear()
        self.answer.fill([row(self.tr(why), kind="bad")])
        self.path.grab_focus()

    def _answered(self):
        rows = answer_rows(self.tr, self.check)
        self.answer.fill(rows)
        if self.check.source.data:
            announce(self, rows[1].get_title())

    def _read(self):
        # the list is long to draw, and hardly ever another one
        if self.store.kept != self._drawn:
            self._show()

    def _show(self):
        tr, kept = self.tr, self.store.kept
        self._drawn = kept
        for group in self._groups:
            self.remove(group)
        self._groups = []
        self.remove(self.more)
        self.finder.set_visible(kept is not None)
        if kept is None:
            failed = row(tr("kept.missing"), kind="bad")
            failed.add_suffix(button(tr("error.again"), self.store.read_files))
            self.about.fill([failed])
        else:
            home = row(tr("kept.home" if kept.home else "kept.no_home"), kind="good" if kept.home else "warning")
            self.about.fill([home])
            words = self.search.get_text().strip()
            items = [(module, f"{entry.path} {module}", entry) for entry in kept.entries for module in entry.modules or ("?",)]
            found = model.groups(items, lambda module: module, words)
            group = Group()
            rows = []
            for module, entries in found:
                name = tr("app.kept.no_module") if module == "?" else module
                made = expander(name, tr("app.kept.places", count=len(entries)), rows=[self._entry(entry) for entry in entries])
                made.set_expanded(bool(words) or module not in self._closed)
                if not words:
                    made.connect("notify::expanded", self._folded, module)
                rows.append(made)
            group.fill(rows or [row(tr("kept.no_match" if words else "kept.none"), kind="about")])
            self.add(group)
            self._groups.append(group)
        self.add(self.more)

    def _folded(self, made, _spec, module):
        (self._closed.discard if made.get_expanded() else self._closed.add)(module)

    def _entry(self, entry):
        made = row(model.shown(entry.path), self.tr("app.kept.file" if entry.file else "app.kept.folder"), title_selectable=True)
        made.add_suffix(button("", lambda: copy(made, entry.path), "flat", icon_name="edit-copy-symbolic", tooltip=self.tr("app.path.copy")))
        made.add_suffix(button(self.tr("kept.check"), lambda: self._check(entry.path), "flat"))
        return made

    def _check(self, path):
        self.look(path)
        self.path.grab_focus()
        self.scroll_to_top()
