"""What the commands print, checked before anything is shown. No GTK in here.

Each parse_ function takes the output and returns a value whose fields have the types below, or
raises Unexpected, or Unsupported for a version this doesn't know. A field a command may leave out
or say null for is None. A word such as a class or a state that isn't known stays as it came; what
shows it says it can't tell, and never something good.
"""

import json
import re
from dataclasses import dataclass, field


class Unexpected(Exception):
    """The output isn't what the command prints."""


class Unsupported(Exception):
    """The output is of another version than this app knows."""


_KINDS = {"text": str, "flag": bool, "number": int, "object": dict, "list": list}


def _is(kind, value):
    if kind == "number":
        return isinstance(value, int) and not isinstance(value, bool)
    if kind == "text":
        return isinstance(value, str) and _encodes(value)
    return isinstance(value, _KINDS[kind])


def _encodes(text):
    # half of a surrogate pair is valid JSON, and nothing GTK can draw
    try:
        text.encode()
    except UnicodeEncodeError:
        return False
    return True


def _need(data, name, kind):
    value = data.get(name)
    if not _is(kind, value):
        raise Unexpected(name)
    return value


def _may(data, name, kind, default=None):
    value = data.get(name)
    if value is None:
        return default
    if not _is(kind, value):
        raise Unexpected(name)
    return value


def _each(items, kind, name):
    if not all(_is(kind, item) for item in items):
        raise Unexpected(name)
    return items


def _texts(data, name):
    return tuple(_each(_may(data, name, "list", []), "text", name))


def _object(text):
    try:
        data = json.loads(text)
    except (ValueError, RecursionError) as error:
        raise Unexpected("not JSON") from error
    if not isinstance(data, dict):
        raise Unexpected("not an object")
    return data


def _versioned(text):
    data = _object(text)
    version = data.get("version")
    if not _is("number", version):
        raise Unexpected("version")
    if version != 1:
        raise Unsupported(version)
    return data


@dataclass(frozen=True)
class Check:
    status: str
    message: str
    hint: str | None
    details: tuple
    waiting: bool


@dataclass(frozen=True)
class Health:
    checks: tuple
    complete: bool
    previous_until: str | None

    def sorted(self):
        """The checks by what they ask for. Only ok passes; a status that isn't known is unclear."""
        kinds = {"failure": [], "warning": [], "unknown": [], "waiting": [], "ok": []}
        for check in self.checks:
            if check.status == "warning" and check.waiting:
                kinds["waiting"].append(check)
            elif check.status in ("ok", "failure", "warning"):
                kinds[check.status].append(check)
            else:
                kinds["unknown"].append(check)
        return kinds


def parse_health(text):
    data = _versioned(text)
    checks = tuple(
        Check(
            _need(check, "status", "text"),
            _need(check, "message", "text"),
            _may(check, "hint", "text"),
            _texts(check, "details"),
            _may(check, "waiting", "flag", False),
        )
        for check in _each(_need(data, "checks", "list"), "object", "checks")
    )
    return Health(checks, _may(data, "complete", "flag", False), _may(data, "previous_root_until", "text"))


@dataclass(frozen=True)
class Lost:
    since: str | None
    complete: bool
    total: int
    rebuilt_total: int
    paths: tuple
    rebuilt: frozenset
    incomplete: str | None
    unlisted: int


def parse_lost(text):
    data = _versioned(text)
    lost = Lost(
        _may(data, "since", "text"),
        _may(data, "complete", "flag", False),
        _need(data, "total", "number"),
        _need(data, "rebuilt_total", "number"),
        tuple(_each(_need(data, "paths", "list"), "text", "paths")),
        frozenset(_each(_need(data, "rebuilt", "list"), "text", "rebuilt")),
        _may(data, "incomplete", "text"),
        _may(data, "unlisted", "number", 0),
    )
    if not 0 <= lost.rebuilt_total <= lost.total or lost.unlisted < 0 or lost.total < len(lost.paths) + lost.unlisted:
        raise Unexpected("total")
    return lost


@dataclass(frozen=True)
class App:
    id: str
    label: str
    category: str
    description: str
    picked: bool
    state: str
    warn: str | None
    unfree: bool
    flatpak: bool
    flatpak_installed: bool | None

    @property
    def pending(self):
        return self.state in ("add", "remove", "download")

    @property
    def installed(self):
        """On this machine now, or picked and nobody can tell, which is listed with those."""
        return self.state in ("installed", "remove") or (self.state == "unknown" and self.picked)


STATES = ("installed", "available", "add", "remove", "download", "unknown")
_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+-]*\Z")


@dataclass(frozen=True)
class Apps:
    desktop: str | None
    running_desktop: str | None
    needs_sudo: bool
    apps: tuple

    @property
    def moves(self):
        """Whether the next rebuild changes the desktop, as (from, to)."""
        if self.desktop and self.running_desktop and self.desktop != self.running_desktop:
            return self.running_desktop, self.desktop
        return None

    @property
    def plan(self):
        """What a rebuild would change, to tell whether that's still what was reviewed."""
        return self.moves, tuple(sorted((a.state, a.id) for a in self.apps if a.pending))


def parse_apps(text):
    data = _versioned(text)
    apps = []
    for app in _each(_need(data, "apps", "list"), "object", "apps"):
        state = _may(app, "state", "text", "unknown")
        made = App(
            _need(app, "id", "text"),
            _need(app, "label", "text"),
            _need(app, "category", "text"),
            _need(app, "description", "text"),
            _need(app, "picked", "flag"),
            state if state in STATES else "unknown",
            _may(app, "warn", "text") or None,
            _may(app, "unfree", "flag", False),
            _may(app, "flatpak", "flag", False),
            _may(app, "flatpak_installed", "flag"),
        )
        # an id goes to a command; the catalog's are plain
        if not _ID.match(made.id):
            raise Unexpected("id")
        apps.append(made)
    if len({app.id for app in apps}) != len(apps):
        raise Unexpected("id")
    return Apps(
        _may(data, "desktop", "text"),
        _may(data, "running_desktop", "text"),
        _may(data, "needs_sudo", "flag", False),
        tuple(apps),
    )


@dataclass(frozen=True)
class Backup:
    configured: bool
    last_result: str | None
    last_success: str | None
    last_check: str | None


@dataclass(frozen=True)
class Keep:
    refusal: str | None
    list: str | None
    entry: str | None
    folder: str | None


@dataclass(frozen=True)
class Facts:
    path: str
    exists: str
    classification: str
    type: str | None
    link: str | None
    mechanism: str | None
    mount: str | None
    source: str | None
    fs_type: str | None
    declared_in: tuple
    inside_declared: str | None
    kept_inside: tuple
    unknown_inside: bool
    backup_coverage: str | None
    backup_reason: str | None
    keep: Keep | None

    def refusal(self):
        """Why there's no keep.nix entry to copy, or None when keep.entry is one. The command has
        the rules; anything short of an entry for a path that's plainly there and wiped is none."""
        keep = self.keep
        if keep and keep.refusal:
            return keep.refusal if keep.refusal in REFUSALS else "unclear"
        if not keep or not keep.entry or keep.list not in ("files", "directories"):
            return "unclear"
        if self.exists != "yes" or self.classification != "ephemeral":
            return "unclear"
        return None


REFUSALS = (
    "gone",
    "unreadable",
    "link",
    "special",
    "already",
    "unknown",
    "name",
    "private",
    "broad",
    "mixed",
    "owner",
)


@dataclass(frozen=True)
class Answer:
    facts: Facts
    backup: Backup


def parse_path(text):
    data = _versioned(text)
    said = _need(data, "backup", "object")
    backup = Backup(
        _need(said, "configured", "flag"),
        _may(said, "last_result", "text"),
        _may(said, "last_success", "text"),
        _may(said, "last_check", "text"),
    )
    paths = _each(_need(data, "paths", "list"), "object", "paths")
    if len(paths) != 1:
        raise Unexpected("paths")
    path = paths[0]
    if not _need(path, "path", "text").startswith("/"):
        raise Unexpected("path")
    backing = _may(path, "backing", "object", {})
    keep = _may(path, "keep", "object")
    if keep is not None:
        keep = Keep(*(_may(keep, name, "text") for name in ("refusal", "list", "entry", "folder")))
    return Answer(
        Facts(
            path=path["path"],
            exists=_need(path, "exists", "text"),
            classification=_need(path, "classification", "text"),
            **{
                name: _may(path, name, "text")
                for name in ("type", "link", "mechanism", "inside_declared", "backup_coverage", "backup_reason")
            },
            **{name: _may(backing, name, "text") for name in ("mount", "source", "fs_type")},
            declared_in=_texts(path, "declared_in"),
            kept_inside=_texts(path, "kept_inside"),
            unknown_inside=_may(path, "unknown_inside", "flag", False),
            keep=keep,
        ),
        backup,
    )


@dataclass(frozen=True)
class KeptPath:
    path: str
    file: bool
    modules: tuple


@dataclass(frozen=True)
class Kept:
    home: bool
    entries: tuple = field(default=())


def parse_kept(text):
    """/etc/ephemeral/kept.json, which the config writes at build time."""
    data = _object(text)
    home, entries = False, []
    for entry in _each(_need(data, "entries", "list"), "object", "entries"):
        path = _need(entry, "path", "text")
        if path == "/home":
            home = True
        else:
            entries.append(KeptPath(path, entry.get("kind") == "file", _texts(entry, "declaredIn")))
    return Kept(home, tuple(sorted(entries, key=lambda e: e.path)))


@dataclass(frozen=True)
class Snapshots:
    count: int
    last: int
    booted: int


def parse_snapshots(text):
    """/run/ephemeral-snapshots/snapshots.json, which the snapshot-dates service writes."""
    data = _versioned(text)
    dates = Snapshots(*(_need(data, name, "number") for name in ("count", "last", "booted")))
    # a date the year of which has more than four digits isn't one
    if not (0 <= dates.last < 2**37 and 0 <= dates.booted < 2**37 and dates.count >= 0):
        raise Unexpected("last")
    return dates
