"""Every `ephemeral ...` in the docs has to reach a command, the way the ephemeral command routes it.

check-doc-commands.py COMMANDS_JSON FILE...

COMMANDS_JSON is the table ephemeral is built with. Only code is read: `inline` spans and fenced
blocks, so prose that happens to say "ephemeral" isn't. It mirrors internal/cli/cli.go; a change
to the routing there needs the same change here.
"""

import json
import re
import shlex
import sys

PERSISTENCE = {"inspect", "audit", "export", "summary", "-h", "--help", "help"}
OWN = {"-h", "--help", "help", "--version"}


def code(text):
    """Yields (line number, code) for each fenced line and each inline span."""
    fenced = False
    for n, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("```"):
            fenced = not fenced
            continue
        if fenced:
            yield n, line
        else:
            for span in line.split("`")[1::2]:
                yield n, span


ENDS = {"|", "||", "&&", ";"}
# what can come before a command name, as in `sudo env X=1 ephemeral ...`
PREFIX = {"sudo", "env", "exec", "time", "-E"}


def invocations(snippet):
    """The arguments of each ephemeral command in a snippet, up to the end of that command.
    Only where ephemeral is the command: `nix flake update ephemeral` names a flake input."""
    try:
        words = shlex.split(snippet, comments=True)
    except ValueError:
        words = snippet.split()
    start = True
    for i, w in enumerate(words):
        if w in ENDS:
            start = True
            continue
        if not start:
            continue
        if w in PREFIX or re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", w):
            continue
        start = False
        if w != "ephemeral":
            continue
        args = []
        for a in words[i + 1:]:
            if a in ENDS or a.startswith((">", "<", "2>")):
                break
            args.append(a)
        yield args


def placeholder(word):
    return bool(re.search(r"[<>{}\[\]…]|\.\.\.", word))


def routes(args, commands):
    """None when args reach something, or why they don't."""
    if not args or placeholder(args[0]):
        return None
    first = args[0]
    if first in OWN:
        return None
    if first == "tui":
        return None if len(args) == 1 else "tui takes no arguments"
    if first == "persistence":
        if len(args) == 1 or placeholder(args[1]) or args[1] in PERSISTENCE:
            return None
        return f"persistence has no {args[1]!r}"
    if first.startswith("-"):
        return f"unknown option {first}"
    best = 0
    for c in commands:
        ws = c["words"]
        if len(ws) <= len(args) and len(ws) > best and args[: len(ws)] == ws:
            best = len(ws)
    if best:
        return None
    if (len(args) == 1 or args[1] in ("-h", "--help")) and any(c["words"][0] == first for c in commands):
        return None  # a group on its own lists its commands
    return f"there's no command {' '.join(args[:2])!r}"


def table(text):
    """The README's table of commands: the words of each and its own name."""
    rows = re.findall(r"^\| `ephemeral ([a-z -]+?)(?: <\w+>)?` \| `([a-z-]+)` \|", text, re.M)
    return {(words, name) for words, name in rows}


def main():
    commands = json.load(open(sys.argv[1]))
    bad, seen = [], 0
    for path in sys.argv[2:]:
        if path.endswith("README.md"):
            listed = table(open(path).read())
            real = {(" ".join(c["words"]), c["name"]) for c in commands}
            for words, name in sorted(listed ^ real):
                where = "isn't in the table" if (words, name) in real else "isn't a command"
                bad.append(f"{path}: `ephemeral {words}` ({name}) {where}")
        with open(path) as f:
            for n, snippet in code(f.read()):
                for args in invocations(snippet):
                    seen += 1
                    why = routes(args, commands)
                    if why:
                        bad.append(f"{path}:{n}: ephemeral {' '.join(args)}: {why}")
    for b in bad:
        print(b)
    # the docs name well over a hundred; a handful means the extraction has broken
    if seen < 50:
        print(f"found only {seen} ephemeral commands in the docs; the extraction has broken")
        sys.exit(1)
    print(f"{seen} ephemeral commands in the docs, {len(bad)} that don't route")
    sys.exit(1 if bad else 0)


main()
