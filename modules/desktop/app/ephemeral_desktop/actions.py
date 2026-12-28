"""What opens in a terminal. Run as a program, it's what the terminal runs. No GTK in here.

Terminals differ in what they make of the words after -e: some join them into a line for a shell.
So a terminal only ever gets this program's path, the name of an action below, and a path as plain
letters and digits. Nothing here comes from what a command printed.
"""

import os
import re
import shutil
import subprocess
import sys

ACTIONS = {
    "menu": ["ephemeral", "tui"],
    "update": ["ephemeral", "update"],
    "versions": ["ephemeral", "update", "--list"],
    "checks": ["sudo", "ephemeral", "doctor"],
    "restore": ["ephemeral", "snapshot", "restore", "PATH"],
    "explore": ["ephemeral", "persistence"],
    "scan": ["sudo", "ephemeral", "doctor", "lost"],
    "previous": ["sudo", "ephemeral", "doctor", "previous"],
    "pick": ["ephemeral", "apps"],
    "apply": ["ephemeral", "apps", "apply"],
    "add": ["ephemeral", "apps", "add", "APP"],
    "remove": ["ephemeral", "apps", "remove", "APP"],
}
# the ones that open a screen of their own, with nothing left to read after it
_SCREENS = ("menu", "explore")

# how each takes a command; any other gets -e, as most do
_TERMINALS = {
    "ptyxis": ["--"],
    "kgx": ["--"],
    "gnome-terminal": ["--"],
    "wezterm": ["start", "--"],
    "foot": [],
    "kitty": [],
}
_FALLBACKS = ("ghostty", "ptyxis", "kgx", "konsole", "foot", "alacritty", "kitty", "xterm")


def command(action, value=None):
    """The command an action stands for, or ValueError when it isn't one or its value isn't fit."""
    if action not in ACTIONS:
        raise ValueError(action)
    argv = list(ACTIONS[action])
    if argv[-1] == "PATH":
        if not value or not value.startswith("/") or re.search(r"[\x00-\x1f\x7f]", value):
            raise ValueError("path")
        argv[-1] = value
    elif argv[-1] == "APP":
        if not value or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", value):
            raise ValueError("app")
        argv[-1] = value
    elif value is not None:
        raise ValueError("value")
    return argv


def encode(value):
    return "x" + os.fsencode(value).hex()


def decode(word):
    if not re.fullmatch(r"x([0-9a-f]{2})+", word):
        raise ValueError("word")
    return os.fsdecode(bytes.fromhex(word[1:]))


def terminal(environ, which=shutil.which):
    """The start of the line that opens a terminal, or None when there isn't one: $TERMINAL as the
    rest of the desktop has it, or else one that's installed."""
    wanted = environ.get("TERMINAL", "")
    # a program, not a line for a shell
    names = ([wanted] if wanted and not re.search(r"\s", wanted) else []) + list(_FALLBACKS)
    for name in names:
        path = which(name)
        if path:
            return [path, *_TERMINALS.get(os.path.basename(name), ["-e"])]
    return None


def handoff(runner, action, value, environ, which=shutil.which):
    """The whole line, or None without a terminal."""
    command(action, value)
    opens = terminal(environ, which)
    if not opens:
        return None
    return [*opens, runner, action, *([encode(value)] if value is not None else [])]


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv == ["--open", "menu"]:
        # the menu entry's own action, which needs no window
        opens = handoff(os.path.abspath(sys.argv[0]), "menu", None, os.environ)
        if opens:
            os.execv(opens[0], opens)
        print("no terminal could be opened; run ephemeral tui in one", file=sys.stderr)
        return 1
    try:
        if not 1 <= len(argv) <= 2:
            raise ValueError("arguments")
        action = argv[0]
        run = command(action, decode(argv[1]) if len(argv) == 2 else None)
    except ValueError:
        print("ephemeral-desktop-run is how the Ephemeral app opens a command in a terminal; ephemeral --help lists them", file=sys.stderr)
        return 2
    try:
        code = subprocess.call(run)
    except KeyboardInterrupt:
        code = 130
    except OSError as error:
        print(f"{run[0]}: {error.strerror}", file=sys.stderr)
        code = 127
    if action not in _SCREENS or code:
        # so the last words can be read
        try:
            input("\nPress Enter to close. ")
        except (EOFError, KeyboardInterrupt):
            pass
    return code


if __name__ == "__main__":
    sys.exit(main())
