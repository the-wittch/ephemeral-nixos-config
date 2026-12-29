"""The few pieces the views share. Text from outside is never read as markup."""

import gi

gi.require_version("Adw", "1")
gi.require_version("Gtk", "4.0")
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk, Pango  # noqa: E402

ICONS = {
    "good": ("object-select-symbolic", "success"),
    "bad": ("dialog-error-symbolic", "error"),
    "warning": ("dialog-warning-symbolic", "warning"),
    "unclear": ("dialog-question-symbolic", "unclear"),
    "waiting": ("document-open-recent-symbolic", None),
    "about": ("dialog-information-symbolic", None),
    # an app the next rebuild adds or removes, and one that's only on offer
    "add": ("list-add-symbolic", "unclear"),
    "remove": ("list-remove-symbolic", "unclear"),
    "offered": ("package-x-generic-symbolic", "dim-label"),
}


def icon(kind):
    image = Gtk.Image(valign=Gtk.Align.CENTER, accessible_role=Gtk.AccessibleRole.PRESENTATION)
    show_icon(image, kind)
    return image


def show_icon(image, kind):
    name, style = ICONS[kind]
    image.set_from_icon_name(name)
    image.set_css_classes([style] if style else [])


def label(text, *styles, selectable=False, xalign=0, **more):
    made = Gtk.Label(label=text, xalign=xalign, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR, selectable=selectable, **more)
    for style in styles:
        made.add_css_class(style)
    return made


def row(title, subtitle="", kind=None, selectable=False, **more):
    """A row of a list, with its text as it is."""
    # markup is off before there is any text, or that text is still read as markup once
    made = Adw.ActionRow(use_markup=False, subtitle_selectable=selectable, **more)
    made.set_title(title)
    made.set_subtitle(subtitle)
    if kind:
        made.add_prefix(icon(kind))
    return made


def expander(title, subtitle="", kind=None, rows=()):
    made = Adw.ExpanderRow(use_markup=False)
    made.set_title(title)
    made.set_subtitle(subtitle)
    if kind:
        made.add_prefix(icon(kind))
    for one in rows:
        made.add_row(one)
    return made


def button(text, clicked, *styles, icon_name=None, tooltip=None, **more):
    made = Gtk.Button(valign=Gtk.Align.CENTER, **more)
    if icon_name and text:
        made.set_child(Adw.ButtonContent(icon_name=icon_name, label=text))
    elif icon_name:
        made.set_icon_name(icon_name)
        # an icon alone says nothing to a screen reader
        made.update_property([Gtk.AccessibleProperty.LABEL], [tooltip])
    else:
        made.set_label(text)
    if tooltip:
        made.set_tooltip_text(tooltip)
    for style in styles:
        made.add_css_class(style)
    made.connect("clicked", lambda _button: clicked())
    return made


def opens_terminal(text, subtitle, clicked):
    """A row that opens a terminal, which its icon and its description say."""
    made = row(text, subtitle, activatable=True)
    made.add_suffix(Gtk.Image(icon_name="utilities-terminal-symbolic", accessible_role=Gtk.AccessibleRole.PRESENTATION))
    made.connect("activated", lambda _row: clicked())
    return made


class Group(Adw.PreferencesGroup):
    """A titled list whose rows can be put in anew, leaving everything around it where it was."""

    def __init__(self, title="", description="", **more):
        super().__init__(title=GLib.markup_escape_text(title), description=GLib.markup_escape_text(description), **more)
        self.rows = []

    def fill(self, rows):
        for old in self.rows:
            self.remove(old)
        self.rows = list(rows)
        for new in self.rows:
            self.add(new)
        self.set_visible(bool(self.rows))


def copy(widget, text):
    widget.get_clipboard().set(text)


def search(words, changed, **more):
    """A search box; its words only show until something is typed, so a screen reader gets them as its name."""
    made = Gtk.SearchEntry(placeholder_text=words, **more)
    for part in (made, made.get_delegate()):
        part.update_property([Gtk.AccessibleProperty.LABEL], [words])
    made.connect("search-changed", lambda _entry: changed())
    return made


def confirm(parent, heading, body, words, go, style=Adw.ResponseAppearance.SUGGESTED):
    """Asks before go(); Escape, and Enter on what has the focus first, change nothing."""
    dialog = Adw.AlertDialog(heading=heading, body=body, body_use_markup=False, close_response="cancel", default_response="cancel")
    for response, text in (("cancel", words[0]), ("go", words[1])):
        dialog.add_response(response, text)
    dialog.set_response_appearance("go", style)
    dialog.connect("response", lambda _dialog, response: go() if response == "go" else None)
    dialog.present(parent)
    return dialog


def choose(parent, folder, start, chosen):
    """The desktop's own dialog for a file or a folder; chosen() gets its path."""
    dialog = Gtk.FileDialog(initial_folder=Gio.File.new_for_path(start), modal=True)

    def done(dialog, result):
        try:
            file = dialog.select_folder_finish(result) if folder else dialog.open_finish(result)
        except GLib.Error:
            return
        path = file.get_path()
        if path:
            chosen(path)

    window = parent.get_root()
    if folder:
        dialog.select_folder(window, None, done)
    else:
        dialog.open(window, None, done)


def announce(widget, text):
    """Says a change to a screen reader, which doesn't look at what changed by itself."""
    widget.announce(text, Gtk.AccessibleAnnouncementPriority.MEDIUM)


__all__ = ["Adw", "Gdk", "Gio", "GLib", "GObject", "Gtk", "Pango"]
