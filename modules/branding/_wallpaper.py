# _wallpaper.py <edition> <width> <height> <wallpaper.svg> <tokens.json> <out.png>
# Draws one edition of the wallpaper at the size asked for. Signature is assets/wallpaper.svg
# itself; the others take its snowflake and compose it for the screen's shape, measured by its
# shorter side. The same arguments always give the same file. Needs rsvg-convert.
import io
import json
import math
import random
import re
import subprocess
import sys

import numpy as np
from PIL import Image

EDITIONS = ("signature", "minimal", "ambient", "dissolve", "monochrome", "light")
# the snowflake's middle and width in the units its paths are drawn in
CX, CY, SPAN = 407.3, -715.8, 503.0
CELL = 14.0
# the full-size rects in wallpaper.svg: what fills a tall screen above and below the art
BACKGROUNDS = 5


def rgb(colour):
    return np.array([int(colour[i : i + 2], 16) for i in (1, 3, 5)], np.float32)


def rsvg(svg, w, h):
    png = subprocess.run(
        ["rsvg-convert", "-w", str(w), "-h", str(h)], input=svg.encode(), stdout=subprocess.PIPE, check=True
    ).stdout
    return Image.open(io.BytesIO(png)).convert("RGBA")


def signature(art, w, h):
    ratio = w / h
    # a tall screen keeps the width the name needs, and more sky above and below it
    vw = 3840 if ratio >= 16 / 9 else max(2160 * ratio, 2000)
    vh = vw / ratio
    x = (3840 - vw) / 2
    # a wide one loses more off the top than off the bottom, where the name is
    y = min(2160 - vh, 300) if vh < 2160 else (2160 - vh) / 2
    size = 'width="3840" height="2160" viewBox="0 0 3840 2160"'
    if art.count(size) != 1:
        sys.exit("the size of wallpaper.svg isn't written the way this looks for it")
    svg = art.replace(size, f'width="{w}" height="{h}" viewBox="{x:g} {y:g} {vw:g} {vh:g}"')
    if vh > 2160:
        svg, stretched = re.subn(
            r'(?m)^(<rect|  <mask id="gridmask"><rect) width="3840" height="2160"',
            rf'\1 x="0" y="{y:g}" width="3840" height="{vh:g}"',
            svg,
        )
        if stretched != BACKGROUNDS:
            sys.exit(f"wallpaper.svg has {stretched} full-size backgrounds to stretch, not {BACKGROUNDS}")
    return rsvg(svg, w, h).convert("RGB")


def arms(art):
    found = re.findall(r'(?m)^<path d="(m [^"]+)" transform="(rotate\([^"]+\))"', art)
    if len(found) != 6:
        sys.exit("the snowflake's six paths weren't found in wallpaper.svg")
    return found


def solid(shapes, x, y):
    """Whether a point is on the snowflake."""
    inside = False
    for shape in shapes:
        for (x1, y1), (x2, y2) in zip(shape, shape[1:] + shape[:1]):
            if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
                inside = not inside
    return inside


def outlines(art):
    """The arms as points."""
    shapes = []
    for path, turn in arms(art):
        angle = math.radians(float(re.match(r"rotate\(([-\d.]+)", turn)[1]))
        x = y = 0.0
        shape = []
        for step in path.removeprefix("m ").removesuffix(" z").split():
            dx, dy = map(float, step.split(","))
            x, y = x + dx, y + dy
            u, v = x - CX, y - CY
            shape.append(
                (CX + u * math.cos(angle) - v * math.sin(angle), CY + u * math.sin(angle) + v * math.cos(angle))
            )
        shapes.append(shape)
    return shapes


def pieces(shapes, rng, along, crumble, trail):
    """The squares missing from the snowflake, and the ones drifting off it. `along` is the way it
    crumbles, 0 for right and 90 for down; `crumble` how much of it goes; `trail` how far."""
    c, s = math.cos(math.radians(along)), math.sin(math.radians(along))
    gone, loose = [], []
    n = math.ceil(SPAN / 2 / CELL) + 1
    for i in range(-n, n):
        for j in range(-n, n):
            u, v = i * CELL, j * CELL
            t = (u * c + v * s) / (SPAN / 2)
            if t < 0.95 - crumble or rng.random() > ((t - 0.95 + crumble) / crumble) ** 1.6:
                continue
            if not solid(shapes, CX + u + CELL / 2, CY + v + CELL / 2):
                continue
            gone.append((CX + u, CY + v))
            for _ in range(1 + (rng.random() < 0.5)):
                far = rng.random() ** 1.8 * trail * SPAN
                aside = rng.gauss(0, 0.06 + 0.16 * far / SPAN) * SPAN
                size = CELL * (0.35 + 0.65 * rng.random()) * (1 - 0.55 * far / (trail * SPAN))
                loose.append(
                    (
                        CX + u + far * c - aside * s,
                        CY + v + far * s + aside * c,
                        size,
                        0.85 * (1 - far / (trail * SPAN)) ** 1.2 + 0.06,
                        rng.randrange(3),
                    )
                )
    return gone, loose


def mark(art, w, h, *, at, width, along=0, crumble=0.75, trail=0.9, ink, line=0.0, glow=0.0):
    """The snowflake alone on a clear layer. `ink` is the gradient's two ends, the opacity of every
    other arm, and the three colours of the loose squares."""
    ends, (even, odd), loose_inks = ink
    gone, loose = pieces(outlines(art), random.Random(7), along, crumble, trail)
    scale = width / SPAN
    grad = "".join(f'<stop offset="{i / (len(ends) - 1):g}" stop-color="{e}"/>' for i, e in enumerate(ends))
    stroke = f' stroke="url(#ink)" stroke-width="{line:g}" stroke-linejoin="round"' if line else ""
    shapes = "".join(
        f'<path d="{d}" transform="{turn}" fill="url(#ink)" fill-opacity="{odd if i % 2 else even:g}"{stroke}/>'
        for i, (d, turn) in enumerate(arms(art))
    )
    holes = "".join(f'<rect x="{x:.2f}" y="{y:.2f}" width="{CELL:g}" height="{CELL:g}"/>' for x, y in gone)
    dust = "".join(
        f'<rect x="{x:.2f}" y="{y:.2f}" width="{s:.2f}" height="{s:.2f}" fill="{loose_inks[k]}" opacity="{o:.3f}"/>'
        for x, y, s, o, k in loose
    )
    x0, y0 = CX - SPAN / 2, CY - SPAN / 2
    body = (
        f'<g transform="translate({at[0] * w:.3f} {at[1] * h:.3f}) scale({scale:.5f}) translate({-CX} {-CY})">'
        f'<g mask="url(#left)">{shapes}</g>{dust}</g>'
    )
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}"><defs>'
        # along the arm it's drawn in, as in the artwork
        f'<linearGradient id="ink" gradientUnits="userSpaceOnUse" x1="170" y1="-960" x2="650" y2="-470">{grad}</linearGradient>'
        f'<mask id="left" maskUnits="userSpaceOnUse" x="{x0 - 20}" y="{y0 - 20}" width="{SPAN + 40}" height="{SPAN + 40}">'
        f'<rect x="{x0 - 20}" y="{y0 - 20}" width="{SPAN + 40}" height="{SPAN + 40}" fill="#fff"/><g fill="#000">{holes}</g></mask>'
        f'<filter id="blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="{0.035 * width:.3f}"/></filter>'
        f"</defs>"
        + (f'<g filter="url(#blur)" opacity="{glow:g}">{body}</g>' if glow else "")
        + body
        + "</svg>"
    )
    return rsvg(svg, w, h)


def field(w, h, base, glows):
    """A flat colour with soft round lights on it: (x, y, radius in short sides, colour, strength)."""
    short = min(w, h)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    out = np.broadcast_to(rgb(base), (h, w, 3)).copy()
    for gx, gy, radius, colour, strength in glows:
        d = np.hypot(x - gx * w, y - gy * h) / (radius * short)
        a = strength * np.exp(-2.2 * d * d)
        out += (rgb(colour) - out) * a[..., None]
    return out


def finish(canvas, layer=None):
    if layer is not None:
        px = np.asarray(layer).astype(np.float32)
        a = px[..., 3:4] / 255
        canvas = canvas * (1 - a) + px[..., :3] * a
    # Dark gradients this wide show steps in 8 bits. An ordered pattern hides them, and unlike
    # noise it still compresses.
    m = np.zeros((1, 1))
    for _ in range(3):
        m = np.block([[4 * m, 4 * m + 2], [4 * m + 3, 4 * m + 1]])
    h, w = canvas.shape[:2]
    pattern = np.tile((m + 0.5) / 64, (h // 8 + 1, w // 8 + 1))[:h, :w, None]
    return Image.fromarray(np.clip(np.floor(canvas + pattern), 0, 255).astype(np.uint8))


def draw(edition, w, h, art, tokens):
    if edition == "signature":
        return signature(art, w, h)
    short, tall = min(w, h), h > w
    surfaces, terminal = tokens["surfaces"], tokens["terminal"]
    night = surfaces["background"]["dark"]
    violet, blue = tokens["gradient"][2], tokens["gradient"][-1]
    accents = [terminal[n]["dark"] for n in ("brandPrimary", "brandHighlight", "brandSecondary")]
    if edition == "ambient":
        return finish(
            field(w, h, night, [(0.32, 0.3, 1.0, violet, 0.2), (0.86, 0.92, 0.85, blue, 0.075)])
        )
    if edition == "minimal":
        at = (0.5, 0.46)
        ink = (tokens["gradient"], (0.16, 0.3), accents)
        layer = mark(art, w, h, at=at, width=0.25 * short, trail=0.55, crumble=0.6, ink=ink, line=6, glow=0.28)
        return finish(field(w, h, night, [(*at, 0.55, violet, 0.12)]), layer)
    if edition == "dissolve":
        at, along = ((0.5, 0.36), 90) if tall else ((0.6, 0.5), 0)
        width = 0.5 * short if tall else 0.42 * short
        trail = 1.6 if tall else min(1.9, 0.36 * w / width)
        ink = (tokens["gradient"], (0.2, 0.42), accents)
        layer = mark(art, w, h, at=at, width=width, along=along, trail=trail, crumble=1.15, ink=ink, line=5, glow=0.22)
        return finish(field(w, h, night, [(*at, 0.8, violet, 0.12)]), layer)
    if edition == "monochrome":
        ink = (["#2c2c30", "#2c2c30"], (0.8, 1), ["#2c2c30"] * 3)
        layer = mark(art, w, h, at=(0.5, 0.48), width=0.34 * short, trail=0.45, crumble=0.5, ink=ink)
        return finish(field(w, h, "#17171a", []), layer)
    lavender, indigo = terminal["brandPrimary"]["light"], terminal["brandHighlight"]["dark"]
    ink = ([lavender, indigo], (0.38, 0.55), [lavender, indigo, terminal["brandSecondary"]["light"]])
    layer = mark(art, w, h, at=(0.5, 0.46), width=0.25 * short, trail=0.5, crumble=0.55, ink=ink)
    paper = field(w, h, "#f5f3fa", [(0.3, 0.2, 0.9, "#ffffff", 0.6), (0.85, 0.95, 0.9, "#e4e2f3", 0.7)])
    return finish(paper, layer)


if __name__ == "__main__":
    edition, width, height, svg, tokens, out = sys.argv[1:]
    if edition not in EDITIONS:
        sys.exit(f"no edition called {edition}; there are {', '.join(EDITIONS)}")
    with open(svg, encoding="utf-8") as f:
        art = f.read()
    with open(tokens, encoding="utf-8") as f:
        draw(edition, int(width), int(height), art, json.load(f)).save(out, optimize=True)
