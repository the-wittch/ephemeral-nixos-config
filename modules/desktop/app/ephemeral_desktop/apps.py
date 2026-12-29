"""The Apps page: what's offered here, what's picked, and the rebuild that makes it so."""

from . import model
from .widgets import Adw, Group, Gtk, announce, button, confirm, icon, label, opens_terminal, row, search, show_icon

FILTERS = ("installed", "all", "pending")
LOOKS = {"installed": "good", "available": "offered", "add": "add", "remove": "remove", "download": "warning", "unknown": "unclear"}


class _AppRow(Adw.ActionRow):
    """One app. The row stays the same while what it says changes, so the focus stays on it."""

    def __init__(self, page, app):
        # Tab goes to its button, as Enter on the row itself would do nothing
        super().__init__(use_markup=False, focusable=False)
        self.set_title(app.label)
        self.page, self.app = page, app
        self.told = None
        self.look = icon("offered")
        self.add_prefix(self.look)
        self.failed = button(page.tr("apps.in_terminal"), self._in_terminal, "flat", visible=False)
        self.spinner = Adw.Spinner(visible=False, valign=Gtk.Align.CENTER, tooltip_text=page.tr("apps.saving"))
        self.act = button("", self._act)
        for part in (self.failed, self.spinner, self.act):
            self.add_suffix(part)

    def show_app(self, app, saving, error):
        tr = self.page.tr
        self.app = app
        now = (app, saving, error)
        if now == self.told:
            return
        self.told = now
        state = "by_hand" if app.state == "available" and app.flatpak_installed else app.state
        show_icon(self.look, LOOKS[app.state])
        tags = [tr("apps.state_" + state)]
        tags += [tr("apps.tag_" + tag) for tag, on in (("flathub", app.flatpak), ("unfree", app.unfree), ("warning", app.warn and not app.picked)) if on]
        lines = [app.description, " · ".join(tags)]
        if saving:
            lines.append(tr("apps.saving"))
        elif error:
            lines.append(tr("apps.failed", app=app.label, error=error[0]))
        self.set_subtitle("\n".join(lines))
        if state == "add":
            word = "apps.undo"
        elif state == "remove":
            word = "apps.keep"
        else:
            word = "apps.remove" if app.picked else "apps.add"
        self.act.set_label(tr(word))
        # every row has one of these, so which app it's for has to be said
        self.act.update_property([Gtk.AccessibleProperty.LABEL], [f"{tr(word)}: {app.label}"])
        self.spinner.set_visible(saving)
        self.failed.set_visible(bool(error) and not saving)

    def _act(self):
        app, page, tr = self.app, self.page, self.page.tr
        # greyed out while it's saved, it would lose the focus
        if app.id in page.store.picks.saving:
            return
        if app.picked or not app.warn:
            page.store.change(app, not app.picked)
            return
        confirm(
            page,
            tr("app.apps.warned", app=app.label),
            app.warn,
            (tr("apps.cancel"), tr("apps.add_anyway")),
            lambda: page.store.change(app, True, warned=True),
            Adw.ResponseAppearance.DESTRUCTIVE,
        )

    def _in_terminal(self):
        error = self.page.store.app_errors.get(self.app.id)
        if error:
            self.page.store.open(error[1], self.app.id)


class AppsPage(Gtk.Box):
    def __init__(self, store):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self.store, self.tr = store, store.tr
        tr = self.tr
        self.filter = "installed"
        self.rows = {}
        self.review = None
        self.search = search(tr("apps.search"), self._narrow, hexpand=True)
        self.again = button("", self._again, "flat", icon_name="view-refresh-symbolic", tooltip=tr("apps.refresh"))
        first = Gtk.Box(spacing=6)
        first.append(self.search)
        first.append(self.again)
        self.tabs = Adw.ToggleGroup(homogeneous=True, can_shrink=True)
        for name in FILTERS:
            self.tabs.add(Adw.Toggle(name=name, label=tr("apps.filter_" + name, count="?")))
        self.tabs.set_active_name(self.filter)
        self.tabs.connect("notify::active-name", self._filtered)
        self.waiting = Gtk.Box(spacing=12)
        self.waiting.add_css_class("card")
        self.says = label("", hexpand=True, margin_top=12, margin_bottom=12, margin_start=12)
        self.open = button(tr("app.apps.review"), self._review, "suggested-action", margin_end=12)
        self.waiting.append(self.says)
        self.waiting.append(self.open)
        self.notes = Group()
        self.all = label(tr("apps.searching_all"), "dim-label", "caption", visible=False)
        top = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, margin_top=12, margin_bottom=8, margin_start=12, margin_end=12)
        for part in (first, self.tabs, self.waiting, self.notes, self.all):
            top.append(part)
        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE, margin_start=12, margin_end=12, margin_bottom=12, valign=Gtk.Align.START)
        self.list.add_css_class("boxed-list")
        self.list.set_filter_func(self._listed)
        self.list.set_header_func(self._header)
        self.none = label("", "dim-label", margin_top=24, xalign=0.5, visible=False)
        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        body.append(self.none)
        body.append(self.list)
        more = Group(margin_top=6, margin_bottom=12, margin_start=12, margin_end=12)
        more.fill([opens_terminal(tr("apps.pick"), tr("terminal.actions"), lambda: store.open("pick"))])
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        page.append(top)
        page.append(Gtk.ScrolledWindow(child=body, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER))
        page.append(more)
        self.append(Adw.Clamp(child=page, maximum_size=800, vexpand=True))
        store.on("apps", self._show)
        self._show()

    def find(self, text=None):
        if text is not None:
            self.search.set_text(text)
        self.search.grab_focus()

    def _again(self):
        if not self.store.picks.loading:
            self.store.load_apps()

    def _filtered(self, tabs, _spec):
        self.filter = tabs.get_active_name()
        self._narrow()

    def _show(self):
        tr, picks = self.tr, self.store.picks
        notes = []
        if picks.error and not picks.loading:
            failed = row(tr("error.prefix", error=picks.error), kind="bad", selectable=True)
            failed.add_suffix(button(tr("error.again"), self._again))
            notes.append(failed)
        elif picks.data is None:
            notes.append(row(tr("apps.loading"), kind="waiting"))
        elif picks.data.needs_sudo:
            notes.append(row(tr("apps.needs_sudo"), kind="about"))
        self.notes.fill(notes)
        apps = picks.data.apps if picks.data else ()
        if [app.id for app in apps] != [made.app.id for made in self.rows.values()] or not apps:
            self.list.remove_all()
            self.rows = {}
            for app in sorted(apps, key=lambda app: (app.category, app.label.lower())):
                self.rows[app.id] = _AppRow(self, app)
                self.list.append(self.rows[app.id])
            self.rows = {app.id: self.rows[app.id] for app in apps}
        for app in apps:
            self.rows[app.id].show_app(app, app.id in picks.saving, self.store.app_errors.get(app.id))
        pending = sum(app.pending for app in apps)
        moves = picks.data.moves if picks.data else None
        self.tabs.get_toggle_by_name("pending").set_label(tr("apps.filter_pending", count=pending if picks.data else "?"))
        self.waiting.set_visible(bool(pending or moves))
        says = [tr("app.apps.waiting", count=pending)] if pending else []
        if moves:
            says.append(tr("apps.review_desktop", to=moves[1], **{"from": moves[0]}) + ".")
        says.append(tr("apps.review_saved" if picks.current else "apps.review_wait"))
        self.says.set_label(" ".join(says))
        self.open.set_sensitive(picks.current)
        if self.review:
            self.review.show_plan()
        self._narrow()

    def _narrow(self):
        words = self.search.get_text().strip()
        self.all.set_visible(bool(words) and self.filter != "all")
        self.list.invalidate_filter()
        self.list.invalidate_headers()
        found = any(self._listed(made) for made in self.rows.values())
        self.list.set_visible(found)
        self.none.set_visible(self.store.picks.data is not None and not found)
        self.none.set_label(self.tr("apps.no_match" if words else "apps.none_" + self.filter))

    def _listed(self, made):
        words, app = self.search.get_text().strip(), made.app
        if words:
            return model.matches(app, words)
        return self.filter == "all" or (app.installed if self.filter == "installed" else app.pending)

    def _header(self, made, before):
        if before and before.app.category == made.app.category:
            made.set_header(None)
        elif not made.get_header():
            made.set_header(label(made.app.category, "heading", margin_top=12, margin_bottom=6, margin_start=14))

    def _review(self):
        if self.store.picks.current and not self.review:
            self.review = ReviewDialog(self.store)
            self.review.connect("closed", self._reviewed)
            self.review.present(self)

    def _reviewed(self, _dialog):
        self.review = None


class ReviewDialog(Adw.Dialog):
    """Everything the next rebuild changes, and Apply. What's shown is what's applied: when the
    list turns out to be another one by then, that has to be looked at first."""

    def __init__(self, store):
        super().__init__(title=store.tr("app.review.title"), content_width=520, content_height=560)
        self.store, self.tr = store, store.tr
        self.plan = None
        self.asking = False
        self.page = Adw.PreferencesPage()
        self.changed = Adw.Banner(use_markup=False)
        self.changed.connect("button-clicked", lambda _banner: self.store.load_apps())
        self.groups = []
        self.apply = button(self.tr("apps.apply"), self._apply, "suggested-action", "pill", margin_top=6)
        about = label(self.tr("app.review.about"), "dim-label", "caption", justify=Gtk.Justification.CENTER, xalign=0.5)
        bottom = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, halign=Gtk.Align.CENTER, margin_bottom=12, margin_start=12, margin_end=12)
        bottom.append(self.apply)
        bottom.append(about)
        view = Adw.ToolbarView(content=self.page)
        view.add_top_bar(Adw.HeaderBar())
        view.add_top_bar(self.changed)
        view.add_bottom_bar(bottom)
        self.set_child(view)
        self.connect("closed", lambda _dialog: self.store.forget_apply())
        self.show_plan()

    def _say(self, text, again=None):
        self.changed.set_title(text)
        self.changed.set_button_label(again)
        self.changed.set_revealed(True)
        announce(self, text)

    def _ready(self):
        """Whether what's shown is something to apply, and is what's saved."""
        return self.store.picks.current and not self.asking and self.plan not in (None, (None, ()))

    def show_plan(self):
        tr, picks = self.tr, self.store.picks
        self.apply.set_sensitive(self._ready())
        if picks.error and not picks.loading:
            self._say(tr("error.prefix", error=picks.error), tr("error.again"))
        if not picks.current:
            return
        plan = picks.data.plan
        if plan == self.plan:
            if self.changed.get_button_label():
                self.changed.set_revealed(False)
            return
        if self.plan is not None:
            self._say(tr("apps.review_changed"))
        self.plan = plan
        for group in self.groups:
            self.page.remove(group)
        self.groups = []
        if picks.data.moves:
            was, to = picks.data.moves
            self._group(tr("app.review.desktop"), [tr("apps.review_desktop", to=to, **{"from": was})])
        for state in ("add", "remove", "download"):
            apps = sorted((app.label for app in picks.data.apps if app.state == state), key=str.lower)
            if apps:
                self._group(tr("app.review." + state, count=len(apps)), apps)
        if not self.groups:
            self._group("", [tr("apps.none_pending")])
        self.apply.set_sensitive(self._ready())

    def _group(self, title, lines):
        group = Group(title)
        group.fill([row(line) for line in lines])
        self.page.add(group)
        self.groups.append(group)

    def _apply(self):
        if not self._ready():
            return
        self.asking = True
        self.apply.set_sensitive(False)
        # still asking when it closes, which takes a moment, so another click opens nothing
        self.store.apply(self.plan, self.close, self._other)

    def _other(self):
        self.asking = False
        self.show_plan()
