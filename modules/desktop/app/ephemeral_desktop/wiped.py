"""The Wiped page: what the next reboot removes. It looks through / only when it's asked to."""

import time

from . import model
from .answers import answer_rows, keep_group
from .store import PathCheck
from .widgets import Adw, Gio, GLib, GObject, Group, Gtk, announce, button, label, opens_terminal, row, search


class _Folder(GObject.Object):
    def __init__(self, name, paths):
        super().__init__()
        self.name, self.paths = name, paths


class _File(GObject.Object):
    def __init__(self, path, rebuilt):
        super().__init__()
        self.path, self.rebuilt = path, rebuilt


class WipedPage(Gtk.Box):
    def __init__(self, store, look):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self.store, self.tr, self._look = store, store.tr, look
        tr = self.tr
        self.show_rebuilt = False
        self._words = ""
        # the folders opened or closed by hand; the rest open when there are few
        self.folded = {}
        self.start = Adw.StatusPage(icon_name="user-trash-symbolic", title=tr("system.lost"), vexpand=True)
        self.begin = button(tr("app.wiped.look"), self._again, "pill", "suggested-action", halign=Gtk.Align.CENTER)
        self.spinner = Adw.Spinner(width_request=32, height_request=32, halign=Gtk.Align.CENTER)
        waits = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        waits.append(self.begin)
        waits.append(self.spinner)
        self.start.set_child(waits)

        self.count = label("", "heading", hexpand=True)
        self.about = label("", "dim-label", "caption")
        self.notes = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.again = button("", self._again, "flat", icon_name="view-refresh-symbolic", tooltip=tr("lost.refresh"))
        head = Gtk.Box(spacing=6)
        head.append(self.count)
        head.append(self.again)
        self.search = search(tr("lost.search"), self._fill)
        self.toggle = Gtk.CheckButton(label="")
        self.toggle.connect("toggled", self._toggled)
        top = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, margin_top=12, margin_bottom=8, margin_start=12, margin_end=12)
        for part in (head, self.about, self.notes, self.search, self.toggle):
            top.append(part)

        # only the rows on screen are made, so thousands of files don't hold the window up
        self.folders = Gio.ListStore(item_type=_Folder)
        self.tree = Gtk.TreeListModel.new(self.folders, False, False, self._children)
        factory = Gtk.SignalListItemFactory()
        factory.connect("setup", self._setup)
        factory.connect("bind", self._bind)
        self.list = Gtk.ListView(model=Gtk.NoSelection(model=self.tree), factory=factory, single_click_activate=True)
        self.list.update_property([Gtk.AccessibleProperty.LABEL], [tr("system.lost")])
        self.list.connect("activate", self._activated)
        self.none = label("", "dim-label", margin_top=24, xalign=0.5)
        listed = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        listed.append(top)
        listed.append(self.none)
        self.scrolled = Gtk.ScrolledWindow(child=self.list, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        listed.append(self.scrolled)
        self.listed = Adw.Clamp(child=listed, maximum_size=900, vexpand=True)

        self.previous = opens_terminal(tr("lost.previous_list"), "", lambda: store.open("previous"))
        self.more = Group(margin_top=6, margin_bottom=12, margin_start=12, margin_end=12)
        self.more.fill(
            [
                opens_terminal(tr("lost.everywhere"), tr("app.terminal.scan"), lambda: store.open("scan")),
                self.previous,
            ]
        )
        for part in (self.start, self.listed, Adw.Clamp(child=self.more, maximum_size=900)):
            self.append(part)
        store.on("lost", self._show)
        store.on("health", self._show_previous)
        self._show()
        self._show_previous()

    def find(self):
        (self.search if self.listed.get_visible() else self.begin).grab_focus()

    def _again(self):
        self.store.load_lost()

    def _show(self):
        tr, source = self.tr, self.store.lost
        found = source.data
        self.start.set_visible(found is None)
        self.listed.set_visible(found is not None)
        self.spinner.set_visible(source.loading)
        self.begin.set_visible(not source.loading)
        if found is None:
            failed = source.error and not source.loading
            self.start.set_title(tr("system.lost"))
            said = tr("lost.loading") if source.loading else tr("error.prefix", error=source.error) if failed else tr("app.wiped.about")
            self.start.set_description(GLib.markup_escape_text(said))
            self.begin.set_label(tr("error.again" if failed else "app.wiped.look"))
            return
        worth = found.total - found.rebuilt_total
        self.count.set_label(tr("lost.count" if found.complete else "lost.count_partial", count=worth))
        read = tr("lost.loading") if source.loading else tr("health.checked", when=time.strftime("%H:%M", source.at))
        self.about.set_label(f"{tr('lost.explain', since=model.when(found.since))} {read}.")
        while self.notes.get_first_child():
            self.notes.remove(self.notes.get_first_child())
        if not found.complete:
            why = "lost.incomplete" if found.incomplete in (None, "permission") else "lost.incomplete_error"
            self.notes.append(label(tr(why), "caption"))
        if found.unlisted:
            self.notes.append(label(tr("lost.unlisted", count=found.unlisted), "caption"))
        if len(found.paths) + found.unlisted < found.total:
            self.notes.append(label(tr("lost.too_many", count=len(found.paths), total=found.total), "caption"))
        if found.rebuilt_total:
            self.toggle.set_label(tr("app.wiped.rebuilt", count=found.rebuilt_total))
        # past the limit they're only counted
        self.toggle.set_visible(bool(found.rebuilt))
        if not source.loading:
            self._fill()
            announce(self, self.count.get_label())

    def _toggled(self, toggle):
        self.show_rebuilt = toggle.get_active()
        self._fill()

    def _fill(self):
        found = self.store.lost.data
        if found is None:
            return
        words = self.search.get_text().strip()
        items = [(path, path, path) for path in found.paths if self.show_rebuilt or path not in found.rebuilt]
        folders = model.groups(items, model.group_of, words)
        self._remember()
        few = sum(len(paths) for _, paths in folders) <= 10
        self.folders.splice(0, self.folders.get_n_items(), [_Folder(name, sorted(paths)) for name, paths in folders])
        # from the end, as opening one moves the ones after it
        for i in reversed(range(len(folders))):
            if words or self.folded.get(folders[i][0], few):
                self.tree.get_child_row(i).set_expanded(True)
        self._words = words
        self.none.set_visible(not folders)
        self.none.set_label(self.tr("lost.no_match" if words else "lost.none"))

    def _remember(self):
        """Which folders are open, and where the list is, before it is filled in again."""
        if not self._words:
            for i in range(self.folders.get_n_items()):
                self.folded[self.folders.get_item(i).name] = self.tree.get_child_row(i).get_expanded()
            at = self.scrolled.get_vadjustment().get_value()
            GLib.idle_add(lambda: self.scrolled.get_vadjustment().set_value(at) or GLib.SOURCE_REMOVE)

    def _children(self, item):
        if not isinstance(item, _Folder):
            return None
        files = Gio.ListStore(item_type=_File)
        rebuilt = self.store.lost.data.rebuilt
        files.splice(0, 0, [_File(path, path in rebuilt) for path in item.paths])
        return files

    def _setup(self, _factory, cell):
        text = label("", hexpand=True)
        side = label("", "dim-label", "caption", valign=Gtk.Align.CENTER)
        line = Gtk.Box(spacing=8, margin_top=6, margin_bottom=6)
        line.append(text)
        line.append(side)
        expander = Gtk.TreeExpander(child=line)
        expander.text, expander.side = text, side
        cell.set_child(expander)

    def _bind(self, _factory, cell):
        line, at = cell.get_child(), cell.get_item()
        line.set_list_row(at)
        item = at.get_item()
        if isinstance(item, _Folder):
            line.text.set_label(model.shown(item.name))
            line.text.add_css_class("heading")
            line.side.set_label(str(len(item.paths)))
            cell.set_accessible_label(f"{model.shown(item.name)}, {len(item.paths)}")
        else:
            line.text.set_label(model.shown(item.path))
            line.text.remove_css_class("heading")
            line.side.set_label(self.tr("app.wiped.made_again") if item.rebuilt else "")
            cell.set_accessible_label(model.shown(item.path))

    def _activated(self, _list, position):
        at = self.tree.get_row(position)
        item = at.get_item()
        if isinstance(item, _Folder):
            at.set_expanded(not at.get_expanded())
        else:
            WipedDialog(self.store, item.path, item.rebuilt, self._look).present(self)

    def _show_previous(self):
        health = self.store.health.data
        until = health and health.previous_until
        self.previous.set_visible(bool(until))
        if until:
            self.previous.set_subtitle(self.tr("lost.previous", until=model.when(until)))


class WipedDialog(Adw.Dialog):
    """One wiped file: what's known of it, and the keep.nix entry for it or its folder."""

    def __init__(self, store, path, rebuilt, look):
        super().__init__(title=store.tr("app.wiped.file"), content_width=620, content_height=640)
        self.store, self.tr, self.path, self.rebuilt = store, store.tr, path, rebuilt
        self.page = Adw.PreferencesPage()
        self.answer = Group()
        self.page.add(self.answer)
        self.keep = None
        self.whole = None
        view = Adw.ToolbarView(content=self.page)
        view.add_top_bar(Adw.HeaderBar())
        self.switch = button("", self._switch, "flat")
        see = button(self.tr("app.wiped.in_kept"), lambda: (self.close(), look(path)), "flat")
        bottom = Gtk.Box(spacing=6, halign=Gtk.Align.CENTER, margin_top=6, margin_bottom=6)
        bottom.append(self.switch)
        bottom.append(see)
        view.add_bottom_bar(bottom)
        self.set_child(view)
        self.check = PathCheck(store, self._show)
        self.connect("closed", lambda _dialog: self.check.clear())
        self.switch.set_visible(False)
        self.check.ask(path)

    def _switch(self):
        if self.check.asked != self.path:
            self.check.ask(self.path)
        elif self.whole:
            self.check.ask(self.whole)

    def _show(self):
        self.answer.fill(answer_rows(self.tr, self.check))
        if self.keep:
            self.page.remove(self.keep)
        self.keep = Group(self.tr("app.keep.title")) if self.rebuilt else keep_group(self.tr, self.check)
        if self.rebuilt:
            self.keep.fill([row(self.tr("app.wiped.rebuilt_why"), kind="about")])
        self.page.add(self.keep)
        data = self.check.source.data
        if data and self.check.asked == self.path:
            self.whole = data.facts.keep.folder if data.facts.keep else None
        single = self.check.asked == self.path
        self.switch.set_label(self.tr("keep.folder" if single else "keep.this"))
        self.switch.set_visible(not self.rebuilt and (bool(self.whole) or not single))
