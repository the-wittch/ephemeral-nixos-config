"""What the app knows and what may be done with it. No GTK in here."""

import os
import re
import time


class Source:
    """What one command said. An answer to a question that was asked again since is dropped."""

    def __init__(self):
        self.data = None
        self.error = None
        self.loading = False
        self.at = None
        self._latest = None

    def start(self):
        self.loading = True
        self._latest = object()
        return self._latest

    def finish(self, token, data, error):
        """Takes the answer if it's still wanted, and says whether it was."""
        if token is not self._latest:
            return False
        self._latest = None
        self.loading = False
        self.data, self.error = data, error
        if data is not None:
            self.at = time.localtime()
        return True

    def drop(self):
        """Stops waiting for an answer that won't come."""
        self.loading = False
        self._latest = None

    def forget(self):
        self.__init__()


class Picks(Source):
    """The app list, and whether it's what's saved, which Apply depends on.

    A list that's asked for while a change is being saved can be from before it, so only one asked
    for with nothing running, and no change started since, counts as current.
    """

    def __init__(self):
        super().__init__()
        self.saving = set()
        self._changes = 0
        self._has = -1
        self._asked = {}

    def start(self):
        token = super().start()
        self._asked = {token: None if self.saving else self._changes}
        return token

    def finish(self, token, data, error):
        if not super().finish(token, data, error):
            return False
        asked = self._asked.pop(token)
        if data is not None and asked is not None:
            self._has = asked
        return True

    def change(self, app_id):
        """Starts a change to one app; False when one is running or the list doesn't have it."""
        if app_id in self.saving or self.data is None or not any(a.id == app_id for a in self.data.apps):
            return False
        self.saving.add(app_id)
        self._changes += 1
        return True

    def changed(self, app_id):
        """One ended, well or not: only a new list says what's saved. True when it was the last."""
        self.saving.discard(app_id)
        return not self.saving

    @property
    def current(self):
        return self.data is not None and not self.loading and not self.saving and self._has == self._changes


def is_text(name):
    """A file's name can have bytes that aren't text, which an entry can't hold."""
    try:
        name.encode()
    except UnicodeEncodeError:
        return False
    return True


def typed_path(text, home):
    """A path as typed, and None; or None and the reason it can't be one. Only spaces in front go,
    since at the end they can be part of the name, and .. stays, since where it leads depends on
    the links before it."""
    path = text.lstrip()
    if not path:
        return None, "path.empty"
    if re.search(r"[\x00-\x1f\x7f]", path):
        return None, "path.control"
    if not is_text(path):
        return None, "path.encoding"
    if path == "~" or path.startswith("~/"):
        path = home + path[1:]
    if not path.startswith("/"):
        return None, "path.relative"
    if len(path.encode()) > 4096:
        return None, "path.long"
    return path, None


def leads_elsewhere(asked, path):
    return path not in (asked, asked.rstrip("/") or "/")


def group_of(path):
    """The folder a path is listed under: three levels down at most, so /var/lib/fwupd/a/b and
    /var/lib/fwupd/c go together, and /etc/foo.conf goes under /etc."""
    parts = path.split("/")
    return "/".join(parts[:4]) if len(parts) > 4 else os.path.dirname(path) or "/"


def groups(items, name, words=""):
    """(name, items) sorted by name, with only the items that have words in them."""
    made = {}
    words = words.strip().lower()
    for key, text, item in items:
        if words in text.lower():
            made.setdefault(name(key), []).append(item)
    return sorted(made.items())


def matches(app, words):
    """Whether an app is what was searched for: every word somewhere in its name, id or text."""
    text = f"{app.label} {app.id} {app.description}".lower()
    return all(word in text for word in words.lower().split())


def clean(text):
    """A command's own words, fit to show: its last lines, where the error is, without colours."""
    text = re.sub(r"\x1b\[[\d;?]*[A-Za-z]", "", text)
    lines = [re.sub(r"[\x00-\x1f\x7f]", " ", line).strip() for line in re.split(r"[\r\n]+", text)]
    said = " ".join([line for line in lines if line][-2:]).removeprefix("error: ")
    return said[:300] + "…" if len(said) > 300 else said


_HIDDEN = {code: 0x2400 + code for code in range(0x20)} | {0x7F: 0x2421}
# more of those, and the marks that turn the text after them around, which could make one name look like another
_HIDDEN |= dict.fromkeys([*range(0x80, 0xA0), 0x061C, 0x200E, 0x200F, *range(0x2028, 0x202F), *range(0x2066, 0x206A)], 0xFFFD)


def shown(name):
    """A file's name on one line, with what can't be seen in it made visible."""
    return name.translate(_HIDDEN)


def when(iso):
    """2026-12-27T14:05:09-05:00 as 14:05 when that's today, and with its date when it isn't."""
    found = re.match(r"(\d+-\d+-\d+)T(\d+:\d+)", iso or "")
    if not found:
        return "?"
    return found[2] if found[1] == time.strftime("%Y-%m-%d") else f"{found[1]} {found[2]}"


def snapshot_status(dates, now):
    """What the snapshots' dates say: a word and when the last one was. They're hourly, so three
    hours without one means they've stopped; not in the first hour after a boot, before snapper has
    caught up with the time the machine was off."""
    if dates is None:
        return "unknown", None
    late = now - dates.last > 3 * 3600 and now - dates.booted > 3600
    if dates.last == 0:
        return ("none" if late else "first"), None
    last = time.strftime("%Y-%m-%dT%H:%M", time.localtime(dates.last))
    return ("stale" if late else "last"), when(last)
