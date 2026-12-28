"""Stands in for the commands: writes down what would run, and answers when a test says so."""

import json
import os

from ephemeral_desktop.contracts import Unexpected, Unsupported
from ephemeral_desktop.words import Words

WORDS = Words(os.path.join(os.environ["EPHEMERAL_DESKTOP_SHARE"], "words.json"))

HEALTH = ["ephemeral-doctor", "--json", "--offline"]
LOST = ["ephemeral-doctor", "lost", "--json", "--limit", "2000"]
BACKUP = ["ephemeral", "persistence", "export", "/etc/ephemeral"]
APPS = ["ephemeral", "apps", "list", "--json"]


class Call:
    def __init__(self, argv, parse, done, highest=0):
        self.argv, self._parse, self._done, self._highest = argv, parse, done, highest
        self.cancelled = self.answered = False

    def cancel(self):
        self.cancelled = True

    def say(self, data=None, why=None):
        """The command's answer; like the real runner, nothing is told once it's cancelled."""
        assert not self.answered, self.argv
        self.answered = True
        if self.cancelled:
            return
        if self._parse is None:
            self._done(why)
        elif why:
            self._done(None, why)
        else:
            try:
                parsed = self._parse(data if isinstance(data, str) else json.dumps(data))
            except Unsupported as error:
                self._done(None, WORDS("error.version", version=error))
            except Unexpected:
                self._done(None, WORDS("error.unexpected"))
            else:
                self._done(parsed, None)


class Runner:
    def __init__(self):
        self.calls, self.spawned = [], []
        self.fail_spawn = False

    def read(self, argv, parse, done, highest=0, timeout=60):
        self.calls.append(Call(argv, parse, done, highest))
        return self.calls[-1]

    def write(self, argv, done):
        self.calls.append(Call(argv, None, done))

    def spawn(self, argv, failed):
        self.spawned.append(argv)
        if self.fail_spawn:
            failed()

    def stop_reads(self):
        for call in self.calls:
            if call._parse and not call.answered:
                call.cancel()

    def last(self, argv):
        return next(call for call in reversed(self.calls) if call.argv == argv)

    def count(self, argv):
        return sum(call.argv == argv for call in self.calls)

    def writes(self):
        return [call.argv for call in self.calls if call._parse is None]


def app(name, **more):
    return {
        "id": name,
        "label": name.upper(),
        "category": "Test",
        "description": f"about {name}",
        "picked": False,
        "state": "available",
        **more,
    }


def apps(*listed, **more):
    return {"version": 1, "desktop": "gnome", "running_desktop": "gnome", "needs_sudo": False, "apps": list(listed), **more}


def path(name, backup=None, **more):
    facts = {
        "path": name,
        "exists": "yes",
        "type": "file",
        "owner": "root",
        "group": "root",
        "mode": "644",
        "link": None,
        "classification": "ephemeral",
        "mechanism": "the /root subvolume",
        "backing": {"mount": "/", "fs_type": "btrfs", "source": "/dev/x", "subvolume": "/root"},
        "declared_in": [],
        "inside_declared": None,
        "verified": None,
        "kept_inside": [],
        "unknown_inside": False,
        "backup_coverage": "excluded",
        "backup_reason": "it isn't in an area the backups read",
        "notes": [],
        "keep": {"refusal": None, "list": "files", "entry": f'"{name}"', "folder": None},
        **more,
    }
    said = {"configured": True, "last_result": "success", "last_success": "2020-01-02T03:04:05+0000", "last_check": None}
    return {"version": 1, "backup": {**said, **(backup or {})}, "paths": [facts]}


def lost(paths, rebuilt=(), **more):
    return {
        "version": 1,
        "since": "2020-01-02T03:04:05+00:00",
        "complete": True,
        "total": len(paths),
        "rebuilt_total": len(rebuilt),
        "paths": list(paths),
        "rebuilt": list(rebuilt),
        **more,
    }


def health(*checks, **more):
    return {"version": 1, "complete": True, "healthy": True, "checks": list(checks), **more}


def check(status, message, **more):
    return {"status": status, "message": message, "hint": None, "details": [], "waiting": False, **more}
