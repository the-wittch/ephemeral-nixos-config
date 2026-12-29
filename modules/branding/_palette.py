# _palette.py <tokens.json> <base16.json> <docs folder>
# Writes the tables in docs/palette.md, between its "generated" marks, and the swatches they show.
# Fails when a pair the interfaces use is harder to read than it should be.
import json
import pathlib
import re
import sys

tokens, base16 = (json.load(open(path)) for path in sys.argv[1:3])
docs = pathlib.Path(sys.argv[3])
swatches = docs / "images" / "palette"
terminal, surfaces = tokens["terminal"], tokens["surfaces"]
problems = []
drawn = set()

CONSOLE = ("black", "red", "green", "yellow", "blue", "magenta", "cyan", "white", "bright black")
# what terminals use each base16 slot for, as Stylix's targets do
ANSI = {
    "base00": "0, the background",
    "base08": "1 and 9",
    "base0B": "2 and 10",
    "base0A": "3 and 11",
    "base0D": "4 and 12",
    "base0E": "5 and 13",
    "base0C": "6 and 14",
    "base05": "7, the text",
    "base03": "8",
    "base07": "15",
}


def value(name, shade="dark"):
    if name == "white":
        return "#ffffff"
    if name == "dimmed":  # GTK draws secondary text at 55%
        return blend(value("text"), value("surface"), 0.55)
    return (terminal.get(name) or surfaces[name])[shade]


def blend(front, back, amount):
    mixed = (int(front[i : i + 2], 16) * amount + int(back[i : i + 2], 16) * (1 - amount) for i in (1, 3, 5))
    return "#" + "".join(f"{round(c):02x}" for c in mixed)


def slot(number):
    """A 256-colour slot, as every terminal draws it."""
    n = int(number)
    if n >= 232:
        return "#" + f"{8 + (n - 232) * 10:02x}" * 3
    n -= 16
    return "#" + "".join(f"{55 + 40 * step if step else 0:02x}" for step in (n // 36, n // 6 % 6, n % 6))


def contrast(one, other):
    def luminance(colour):
        parts = (int(colour[i : i + 2], 16) / 255 for i in (1, 3, 5))
        parts = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in parts]
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]

    high, low = sorted((luminance(one), luminance(other)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def swatch(colour):
    drawn.add(colour[1:])
    # with an ordinary space, a narrow column breaks the value itself in two
    return f"![](images/palette/{colour[1:]}.svg)\u00a0`{colour}`"


def table(head, rows):
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    return "\n".join(lines + ["| " + " | ".join(row) + " |" for row in rows])


def site(token):
    return re.sub(r"--[a-z0-9-]+", lambda name: f"`{name[0]}`", token["site"])


def colours():
    return table(
        ("token", "on dark", "on light", "256 colours, dark / light", "16 colours", "on the site"),
        [
            (
                f"`terminal.{name}`",
                swatch(t["dark"]),
                swatch(t["light"]),
                f"{t['ansi256']} / {t['ansi256Light']}",
                f"{t['ansi16']}, {CONSOLE[int(t['ansi16'])]}",
                site(t),
            )
            for name, t in terminal.items()
        ],
    )


def backgrounds():
    return table(
        ("token", "on dark", "on the site"),
        [(f"`surfaces.{name}`", swatch(t["dark"]), site(t)) for name, t in surfaces.items()],
    )


def scheme():
    return table(
        ("slot", "token", "colour", "terminal colour"),
        [(f"`{name}`", f"`{token}`", swatch(value(token)), ANSI.get(name, "")) for name, token in base16.items()],
    )


def gradient():
    return " → ".join(swatch(colour) for colour in tokens["gradient"])


def pairs(rows, shade="dark"):
    out = []
    for role, front, back, need, *where in rows:
        a, b = value(front, shade), value(back, shade)
        got = contrast(a, b)
        if need and got < need:
            problems.append(f"{role}: {front} on {back} is {got:.2f}:1, needs {need}:1")
        out.append((role, f"{swatch(a)} on {swatch(b)}", f"{int(got * 100) / 100:.2f}:1", f"{need}:1" if need else "none; decoration", *where))
    return table(("role", "text on background", "measured", "at least", "where")[: len(out[0])], out)


def dark():
    return pairs(
        [
            ("body", "text", "background", 4.5, "desktop apps, terminals"),
            ("body on a card", "text", "surface", 4.5, "desktop apps"),
            ("headings", "textStrong", "background", 4.5, "the site, editors"),
            ("secondary", "muted", "background", 4.5, "commands, installer"),
            ("secondary on a card", "muted", "surface", 4.5, "Noctalia"),
            ("secondary on a card, as GTK dims it", "dimmed", "surface", 4.5, "the Ephemeral app"),
            ("hints", "faint", "background", 4.5, "commands, installer"),
            ("the cursor's row", "text", "surfaceSelected", 4.5, "commands"),
            ("secondary on a selected row", "muted", "surfaceSelected", 4.5, "desktop apps"),
            ("the accent on that row", "brandPrimary", "surfaceSelected", 4.5, "commands"),
            ("a filled button", "background", "brandPrimary", 4.5, "GTK, Noctalia, the installer's cursor"),
            ("a filled button", "ink", "brandPrimary", 4.5, "the site, `gum`"),
            ("focus ring, active border", "brandPrimary", "background", 3, "niri, Umbriel, GTK"),
            ("a link, a key", "brandPrimary", "background", 4.5, "everywhere"),
            ("information", "brandSecondary", "background", 4.5, "everywhere"),
            ("success", "success", "background", 4.5, "everywhere"),
            ("success on a card", "success", "surface", 4.5, "app, panel"),
            ("warning", "warning", "background", 4.5, "everywhere"),
            ("warning on a card", "warning", "surface", 4.5, "app, panel"),
            ("error", "critical", "background", 4.5, "everywhere"),
            ("error on a card", "critical", "surface", 4.5, "app, panel"),
            ("rules", "line", "background", None, "commands, the site"),
        ]
    )


def light():
    names = ("muted", "secondary"), ("faint", "hints"), ("brandPrimary", "keys, the accent"), ("brandSecondary", "information")
    states = ("success", "success"), ("warning", "warning"), ("critical", "error")
    return pairs(
        [(role, name, "white", 4.5) for name, role in names + states]
        + [
            ("the accent on the cursor's row", "brandPrimary", "surfaceSelected", 4.5),
            ("rules", "line", "white", None),
        ],
        "light",
    )


def slots():
    """The 256-colour slots aren't the same colours, so they're measured too."""
    for name, t in terminal.items():
        if name in ("line", "surfaceSelected"):
            continue
        for number, back, row in (
            (t["ansi256"], value("background"), terminal["surfaceSelected"]["ansi256"]),
            (t["ansi256Light"], "#ffffff", terminal["surfaceSelected"]["ansi256Light"]),
        ):
            behind = [("the background", back)] + ([("the cursor's row", slot(row))] if name == "brandPrimary" else [])
            for what, ground in behind:
                if (got := contrast(slot(number), ground)) < 4.5:
                    problems.append(f"{name}: slot {number} on {what} is {got:.2f}:1, needs 4.5:1")


page = docs / "palette.md"
text = page.read_text()
for part in (colours, backgrounds, gradient, scheme, dark, light):
    mark = part.__name__
    text, found = re.subn(
        rf"(<!-- generated: {mark} -->\n).*?(<!-- end -->)", lambda m, part=part: f"{m[1]}\n{part()}\n\n{m[2]}", text, flags=re.S
    )
    if found != 1:
        problems.append(f"docs/palette.md has {found} places for {mark}, not 1")
slots()
if problems:
    sys.exit("\n".join(problems))

page.write_text(text)
swatches.mkdir(parents=True, exist_ok=True)
for old in swatches.glob("*.svg"):
    if old.stem not in drawn:
        old.unlink()
for colour in drawn:
    (swatches / f"{colour}.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="28" height="16"><rect x=".5" y=".5" width="27" height="15" rx="3" fill="#{colour}" stroke="#808080"/></svg>\n'
    )
