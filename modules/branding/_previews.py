# _previews.py <tokens.json> <Plex Sans .otf dir> <JetBrains Mono .ttf dir> <wallpapers dir> <icons dir> <out>
# The sheets for looking the art over, and the pictures GitHub shows when a repo is shared.
import glob
import json
import sys

from PIL import Image, ImageDraw, ImageFont

tokens, sans, mono, walls, icons, out = sys.argv[1:]
with open(tokens, encoding="utf-8") as f:
    tokens = json.load(f)
BG = tokens["surfaces"]["background"]["dark"]
TEXT = tokens["surfaces"]["textStrong"]["dark"]
MUTED = tokens["terminal"]["muted"]["dark"]
LINE = tokens["terminal"]["line"]["dark"]
ACCENT = tokens["terminal"]["brandPrimary"]["dark"]
LIGHT = "#f2f1f7"

EDITIONS = [
    ("signature", "Signature", "The name and the circuitry, as at boot. The default."),
    ("minimal", "Minimal", "The snowflake, small, and nothing else."),
    ("ambient", "Ambient", "Colour only, for a screen full of windows."),
    ("dissolve", "Dissolve", "The snowflake, larger and coming apart."),
    ("monochrome", "Monochrome", "Charcoal, without colour or glow."),
    ("light", "Light", "For a light desktop."),
]


def font(where, name, size):
    return ImageFont.truetype(glob.glob(f"{where}/**/{name}", recursive=True)[0], size)


def plex(size, weight="Regular"):
    return font(sans, f"IBMPlexSans-{weight}.otf", size)


def code(size, weight="Regular"):
    return font(mono, f"JetBrainsMono-{weight}.ttf", size)


def icon(name, size):
    return Image.open(f"{icons}/{name}-{size}.png").convert("RGBA")


def wallpaper_sheet():
    w, h, gap, words = 640, 360, 40, 64
    sheet = Image.new("RGB", (2 * w + 3 * gap, 3 * (h + words) + 4 * gap), BG)
    d = ImageDraw.Draw(sheet)
    for i, (key, name, about) in enumerate(EDITIONS):
        x, y = gap + i % 2 * (w + gap), gap + i // 2 * (h + words + gap)
        shot = Image.open(f"{walls}/{key}-1920x1080.png").resize((w, h), Image.LANCZOS)
        sheet.paste(shot, (x, y))
        d.rectangle((x - 1, y - 1, x + w, y + h), outline=LINE)
        d.text((x, y + h + 10), name, font=plex(22, "SemiBold"), fill=TEXT)
        d.text((x, y + h + 38), about, font=plex(17), fill=MUTED)
    sheet.save(f"{out}/wallpapers.png", optimize=True)


def shapes_sheet():
    """Every edition on a wide and on a tall screen, and a 4:3 screen's crop out of the middle."""
    gap, tall = 32, 480
    rows = [("3440x1440", 1147), ("1440x2560", 270), ("4:3 crop", 640)]
    wide = sum(w for _, w in rows) + gap * 4
    sheet = Image.new("RGB", (wide, len(EDITIONS) * (tall + gap) + gap + 40), BG)
    d = ImageDraw.Draw(sheet)
    x = gap
    for size, w in rows:
        d.text((x, gap - 6), size, font=code(20), fill=MUTED)
        for i, (key, _, _) in enumerate(EDITIONS):
            if size == "4:3 crop":
                shot = Image.open(f"{walls}/{key}-1920x1080.png").crop((240, 0, 1680, 1080))
            else:
                shot = Image.open(f"{walls}/{key}-{size}.png")
            sheet.paste(shot.resize((w, round(w * shot.height / shot.width)), Image.LANCZOS), (x, gap + 40 + i * (tall + gap)))
        x += w + gap
    sheet.save(f"{out}/wallpaper-shapes.png", optimize=True)


def icon_sheet():
    sizes, big = (16, 22, 24, 32, 48, 64, 128, 256), 160
    wide, high = 1500, 1120
    sheet = Image.new("RGB", (wide, high), BG)
    d = ImageDraw.Draw(sheet)
    d.rectangle((0, high // 2, wide, high), fill=LIGHT)
    for half, (ink, soft, marks) in enumerate(((TEXT, MUTED, "bar"), (BG, "#625e7a", "dark"))):
        top = half * high // 2 + 28
        for j, name in enumerate(("app", marks)):
            y = top + j * 262
            d.text((32, y), ("App icon" if j == 0 else "Symbolic") + ", at its own size", font=plex(18, "SemiBold"), fill=ink)
            x = 32
            for size in sizes if j == 0 else sizes[:6]:
                img = icon(name, size)
                sheet.paste(img, (x, y + 40), img)
                if size < 256:
                    d.text((x, y + 44 + max(size, 24)), str(size), font=code(13), fill=soft)
                x += max(size, 24) + 24
            x = 800
            d.text((x, y), "16, 22, 32 and 48, enlarged", font=plex(18, "SemiBold"), fill=ink)
            for size in (16, 22, 32, 48):
                img = icon(name, size).resize((big, big), Image.NEAREST)
                sheet.paste(img, (x, y + 40), img)
                x += big + 12
    sheet.save(f"{out}/icons.png", optimize=True)


def lockup(sheet, x, y, size):
    mark = Image.open(f"{icons}/mark.png").convert("RGBA")
    mark = mark.resize((round(size * 1.24), size), Image.LANCZOS)
    sheet.paste(mark, (x, y), mark)
    d = ImageDraw.Draw(sheet)
    face = code(round(size * 0.62), "Medium")
    x += round(size * 1.24) + round(size * 0.24)
    for word, ink in (("ephemeral", TEXT), ("·", MUTED), ("nix", TEXT)):
        d.text((x, y + size / 2), word, font=face, fill=ink, anchor="lm")
        x += d.textlength(word, font=face)


def social(name, title, line):
    # cut from the right, so the snowflake leaves room for the words
    sheet = Image.open(f"{walls}/dissolve-1536x640.png").convert("RGB").crop((0, 0, 1280, 640))
    lockup(sheet, 72, 72, 54)
    d = ImageDraw.Draw(sheet)
    for i, words in enumerate(title):
        d.text((72, 236 + i * 74), words, font=plex(64, "SemiBold"), fill=TEXT)
    for i, words in enumerate(line):
        d.text((72, 420 + i * 36), words, font=plex(26), fill=MUTED)
    d.text((72, 552), f"github.com/the-wittch/{name}", font=code(20), fill=ACCENT)
    sheet.save(f"{out}/social-{name}.png", optimize=True)


wallpaper_sheet()
shapes_sheet()
icon_sheet()
social("ephemeral-nixos", ("Install NixOS,", "encrypted."), ("A fresh root at every boot,", "with your files kept."))
social("ephemeral-nixos-config", ("A fresh root", "at every boot."), ("Your home folder and", "what you choose, kept."))
