# Palette

The colours, fonts and pairs Ephemeral Nix uses, for a terminal or editor theme, a wallpaper, or anything else that should match it. [`modules/branding/tokens.json`](../modules/branding/tokens.json) has the same values for a program to read. What each colour means, and the rules for a new screen, are in [DESIGN.md](../DESIGN.md).

## In short

- **Background** near-black violet, **text** pale lavender-grey.
- **Lavender** is the one accent: the selected row, focus, links, keys and the main button.
- **Blue** is information, **green** a check that passed, **amber** something to look at, **red** something wrong or about to be erased. Each comes with a symbol or a word, never alone.
- **IBM Plex Sans** for the interface, **JetBrains Mono** for code.

## Colours

The light column is for text on a light terminal. There's no light theme behind it: the desktop is dark, and a light one would need backgrounds this file doesn't have.

<!-- generated: colours -->

| token | on dark | on light | 256 colours, dark / light | 16 colours | on the site |
|---|---|---|---|---|---|
| `terminal.muted` | ![](images/palette/9a97b3.svg) `#9a97b3` | ![](images/palette/625e7a.svg) `#625e7a` | 103 / 60 | 8, bright black | `--muted` |
| `terminal.faint` | ![](images/palette/817e9e.svg) `#817e9e` | ![](images/palette/76738c.svg) `#76738c` | 244 / 243 | 8, bright black | `--faint` |
| `terminal.line` | ![](images/palette/363349.svg) `#363349` | ![](images/palette/d4d1e2.svg) `#d4d1e2` | 237 / 188 | 8, bright black | `--line-strong` |
| `terminal.surfaceSelected` | ![](images/palette/24213a.svg) `#24213a` | ![](images/palette/e9e5f7.svg) `#e9e5f7` | 236 / 255 | 0, black | a step above `--surface-2` |
| `terminal.brandPrimary` | ![](images/palette/c4a0fb.svg) `#c4a0fb` | ![](images/palette/6f4bc0.svg) `#6f4bc0` | 183 / 61 | 5, magenta | `--accent` |
| `terminal.brandSecondary` | ![](images/palette/8cc8f2.svg) `#8cc8f2` | ![](images/palette/2f6f9e.svg) `#2f6f9e` | 117 / 25 | 4, blue | `--blue` |
| `terminal.brandHighlight` | ![](images/palette/7a7cf0.svg) `#7a7cf0` | ![](images/palette/4d50c4.svg) `#4d50c4` | 105 / 62 | 4, blue | `--indigo` |
| `terminal.success` | ![](images/palette/a6e3a1.svg) `#a6e3a1` | ![](images/palette/2e7d32.svg) `#2e7d32` | 151 / 28 | 2, green | none; the site never reports a check |
| `terminal.warning` | ![](images/palette/f0c27a.svg) `#f0c27a` | ![](images/palette/8a5d0f.svg) `#8a5d0f` | 222 / 94 | 3, yellow | `--amber` |
| `terminal.critical` | ![](images/palette/f0919b.svg) `#f0919b` | ![](images/palette/b4323f.svg) `#b4323f` | 210 / 131 | 1, red | `--red` |

<!-- end -->

`line` and `surfaceSelected` are a rule and a background. Text in either can't be read.

## Backgrounds and text

These only have a dark value.

<!-- generated: backgrounds -->

| token | on dark | on the site |
|---|---|---|
| `surfaces.background` | ![](images/palette/0e0d16.svg) `#0e0d16` | `--bg` |
| `surfaces.surface` | ![](images/palette/15141f.svg) `#15141f` | `--surface` |
| `surfaces.surface2` | ![](images/palette/1c1a29.svg) `#1c1a29` | `--surface-2` |
| `surfaces.text` | ![](images/palette/d9d8ea.svg) `#d9d8ea` | `--text` |
| `surfaces.textStrong` | ![](images/palette/f0f0fb.svg) `#f0f0fb` | `--text-strong` |
| `surfaces.pink` | ![](images/palette/ee9fd5.svg) `#ee9fd5` | `--pink` |
| `surfaces.ink` | ![](images/palette/150b26.svg) `#150b26` | `--accent-ink`, text on the accent |

<!-- end -->

## The gradient

For the wordmark and artwork, in this order, left to right. Not for text to read, or for a state:

<!-- generated: gradient -->

![](images/palette/c084fc.svg) `#c084fc` → ![](images/palette/a855f7.svg) `#a855f7` → ![](images/palette/8b5cf6.svg) `#8b5cf6` → ![](images/palette/6366f1.svg) `#6366f1` → ![](images/palette/3b82f6.svg) `#3b82f6` → ![](images/palette/38bdf8.svg) `#38bdf8`

<!-- end -->

The site's `--neon` is a shorter version, with the first, fourth and last of them.

## The desktop's base16 scheme

What [Stylix](https://github.com/nix-community/stylix) gets, from [`_base16.nix`](../modules/branding/_base16.nix). It isn't the usual order: the accent is in `base0D`, where Stylix's targets look for one, so a terminal's "blue" is lavender and its "cyan" is the site's blue.

<!-- generated: scheme -->

| slot | token | colour | terminal colour |
|---|---|---|---|
| `base00` | `background` | ![](images/palette/0e0d16.svg) `#0e0d16` | 0, the background |
| `base01` | `surface` | ![](images/palette/15141f.svg) `#15141f` |  |
| `base02` | `surfaceSelected` | ![](images/palette/24213a.svg) `#24213a` |  |
| `base03` | `faint` | ![](images/palette/817e9e.svg) `#817e9e` | 8 |
| `base04` | `muted` | ![](images/palette/9a97b3.svg) `#9a97b3` |  |
| `base05` | `text` | ![](images/palette/d9d8ea.svg) `#d9d8ea` | 7, the text |
| `base06` | `textStrong` | ![](images/palette/f0f0fb.svg) `#f0f0fb` |  |
| `base07` | `textStrong` | ![](images/palette/f0f0fb.svg) `#f0f0fb` | 15 |
| `base08` | `critical` | ![](images/palette/f0919b.svg) `#f0919b` | 1 and 9 |
| `base09` | `pink` | ![](images/palette/ee9fd5.svg) `#ee9fd5` |  |
| `base0A` | `warning` | ![](images/palette/f0c27a.svg) `#f0c27a` | 3 and 11 |
| `base0B` | `success` | ![](images/palette/a6e3a1.svg) `#a6e3a1` | 2 and 10 |
| `base0C` | `brandSecondary` | ![](images/palette/8cc8f2.svg) `#8cc8f2` | 6 and 14 |
| `base0D` | `brandPrimary` | ![](images/palette/c4a0fb.svg) `#c4a0fb` | 4 and 12 |
| `base0E` | `brandHighlight` | ![](images/palette/7a7cf0.svg) `#7a7cf0` | 5 and 13 |
| `base0F` | `line` | ![](images/palette/363349.svg) `#363349` |  |

<!-- end -->

`base0F` is the colour of a rule, so an editor that uses it for text shows that text very dimly.

## Pairs that work

Measured with WCAG's formula on these exact colours. Ordinary text needs 4.5:1; large text, focus rings and symbols need 3:1.

On dark:

<!-- generated: dark -->

| role | text on background | measured | at least | where |
|---|---|---|---|---|
| body | ![](images/palette/d9d8ea.svg) `#d9d8ea` on ![](images/palette/0e0d16.svg) `#0e0d16` | 13.75:1 | 4.5:1 | desktop apps, terminals |
| body on a card | ![](images/palette/d9d8ea.svg) `#d9d8ea` on ![](images/palette/15141f.svg) `#15141f` | 12.98:1 | 4.5:1 | desktop apps |
| headings | ![](images/palette/f0f0fb.svg) `#f0f0fb` on ![](images/palette/0e0d16.svg) `#0e0d16` | 17.06:1 | 4.5:1 | the site, editors |
| secondary | ![](images/palette/9a97b3.svg) `#9a97b3` on ![](images/palette/0e0d16.svg) `#0e0d16` | 6.84:1 | 4.5:1 | commands, installer |
| secondary on a card | ![](images/palette/9a97b3.svg) `#9a97b3` on ![](images/palette/15141f.svg) `#15141f` | 6.46:1 | 4.5:1 | Noctalia |
| secondary on a card, as GTK dims it | ![](images/palette/81808f.svg) `#81808f` on ![](images/palette/15141f.svg) `#15141f` | 4.70:1 | 4.5:1 | the Ephemeral app |
| hints | ![](images/palette/817e9e.svg) `#817e9e` on ![](images/palette/0e0d16.svg) `#0e0d16` | 4.97:1 | 4.5:1 | commands, installer |
| the cursor's row | ![](images/palette/d9d8ea.svg) `#d9d8ea` on ![](images/palette/24213a.svg) `#24213a` | 11.05:1 | 4.5:1 | commands |
| secondary on a selected row | ![](images/palette/9a97b3.svg) `#9a97b3` on ![](images/palette/24213a.svg) `#24213a` | 5.50:1 | 4.5:1 | desktop apps |
| the accent on that row | ![](images/palette/c4a0fb.svg) `#c4a0fb` on ![](images/palette/24213a.svg) `#24213a` | 7.21:1 | 4.5:1 | commands |
| a filled button | ![](images/palette/0e0d16.svg) `#0e0d16` on ![](images/palette/c4a0fb.svg) `#c4a0fb` | 8.97:1 | 4.5:1 | GTK, Noctalia, the installer's cursor |
| a filled button | ![](images/palette/150b26.svg) `#150b26` on ![](images/palette/c4a0fb.svg) `#c4a0fb` | 8.81:1 | 4.5:1 | the site, `gum` |
| focus ring, active border | ![](images/palette/c4a0fb.svg) `#c4a0fb` on ![](images/palette/0e0d16.svg) `#0e0d16` | 8.97:1 | 3:1 | niri, Umbriel, GTK |
| a link, a key | ![](images/palette/c4a0fb.svg) `#c4a0fb` on ![](images/palette/0e0d16.svg) `#0e0d16` | 8.97:1 | 4.5:1 | everywhere |
| information | ![](images/palette/8cc8f2.svg) `#8cc8f2` on ![](images/palette/0e0d16.svg) `#0e0d16` | 10.71:1 | 4.5:1 | everywhere |
| success | ![](images/palette/a6e3a1.svg) `#a6e3a1` on ![](images/palette/0e0d16.svg) `#0e0d16` | 12.98:1 | 4.5:1 | everywhere |
| success on a card | ![](images/palette/a6e3a1.svg) `#a6e3a1` on ![](images/palette/15141f.svg) `#15141f` | 12.26:1 | 4.5:1 | app, panel |
| warning | ![](images/palette/f0c27a.svg) `#f0c27a` on ![](images/palette/0e0d16.svg) `#0e0d16` | 11.67:1 | 4.5:1 | everywhere |
| warning on a card | ![](images/palette/f0c27a.svg) `#f0c27a` on ![](images/palette/15141f.svg) `#15141f` | 11.02:1 | 4.5:1 | app, panel |
| error | ![](images/palette/f0919b.svg) `#f0919b` on ![](images/palette/0e0d16.svg) `#0e0d16` | 8.48:1 | 4.5:1 | everywhere |
| error on a card | ![](images/palette/f0919b.svg) `#f0919b` on ![](images/palette/15141f.svg) `#15141f` | 8.01:1 | 4.5:1 | app, panel |
| rules | ![](images/palette/363349.svg) `#363349` on ![](images/palette/0e0d16.svg) `#0e0d16` | 1.58:1 | none; decoration | commands, the site |

<!-- end -->

On a light terminal, measured on white:

<!-- generated: light -->

| role | text on background | measured | at least |
|---|---|---|---|
| secondary | ![](images/palette/625e7a.svg) `#625e7a` on ![](images/palette/ffffff.svg) `#ffffff` | 6.17:1 | 4.5:1 |
| hints | ![](images/palette/76738c.svg) `#76738c` on ![](images/palette/ffffff.svg) `#ffffff` | 4.56:1 | 4.5:1 |
| keys, the accent | ![](images/palette/6f4bc0.svg) `#6f4bc0` on ![](images/palette/ffffff.svg) `#ffffff` | 6.09:1 | 4.5:1 |
| information | ![](images/palette/2f6f9e.svg) `#2f6f9e` on ![](images/palette/ffffff.svg) `#ffffff` | 5.40:1 | 4.5:1 |
| success | ![](images/palette/2e7d32.svg) `#2e7d32` on ![](images/palette/ffffff.svg) `#ffffff` | 5.12:1 | 4.5:1 |
| warning | ![](images/palette/8a5d0f.svg) `#8a5d0f` on ![](images/palette/ffffff.svg) `#ffffff` | 5.74:1 | 4.5:1 |
| error | ![](images/palette/b4323f.svg) `#b4323f` on ![](images/palette/ffffff.svg) `#ffffff` | 6.05:1 | 4.5:1 |
| the accent on the cursor's row | ![](images/palette/6f4bc0.svg) `#6f4bc0` on ![](images/palette/e9e5f7.svg) `#e9e5f7` | 4.94:1 | 4.5:1 |
| rules | ![](images/palette/d4d1e2.svg) `#d4d1e2` on ![](images/palette/ffffff.svg) `#ffffff` | 1.49:1 | none; decoration |

<!-- end -->

Pairs to avoid:

- `textStrong` or white on lavender. Use `background` or `ink` on it.
- `faint` on `surfaceSelected`. In 256 colours `muted` is too close to it as well, so the commands leave text on the selected row in the terminal's own colour.
- Anything over the Signature wallpaper's snowflake or name without a solid or blurred panel behind it.

## Where it isn't exactly this

- **Plasma** takes its colours from the wallpaper. Pick one of the [Ephemeral wallpapers](appearance.md#wallpaper) for a violet close to this one.
- **GNOME** shows blue in its accent setting, which can't name this lavender. Apps still get the lavender.
- **Noctalia** has its own roles (primary, tertiary, error), filled from the base16 scheme. It has none for a warning or a success, so the Ephemeral panel sets those two itself.
- **16 colours:** the terminal picks the shade. On the installer's console the 16 are set to this palette.
- **High contrast** on GNOME, and `NO_COLOR` in a terminal, take over from all of this.

The site has a few more, such as `--accent-hover`, that nothing here uses, so they aren't in the token file.

## Using it

In a module of your own, the desktop's scheme with one colour changed:

```nix
{
  flake.modules.nixos.pc = {
    stylix.override.base0D = "8cc8f2"; # without the #
  };
}
```

The `ephemeral` commands keep their own lavender. [Appearance](appearance.md#theme) shows how to use another scheme altogether.

From a script:

```bash
jq -r '.terminal.brandPrimary.dark' modules/branding/tokens.json
```

## Where a value comes from

1. The site's `src/styles/global.css` is where a colour starts. The `site` field in the token file names the variable, or says why there isn't one.
2. `modules/branding/tokens.json` is what everything in this repo reads or is tested against, and what the installer takes from the release it pins.
3. `modules/branding/_base16.nix` says which token fills which slot on the desktop.

After changing the second or third, make the tables and swatches on this page again:

```bash
nix run path:.#palette
```

The `palette` check fails when that was forgotten, or when one of the pairs above falls below its limit.
