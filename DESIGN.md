# Design

The website, [ephemeral-nix.sh](https://ephemeral-nix.sh), is where the look comes from. Everything else takes its values from there rather than having its own.

## Where the values are

[`modules/branding/tokens.json`](modules/branding/tokens.json) has the site's colours, the few departures from them, and the two typefaces. Each interface reads it, or is tested against it, so changing a colour is one edit. [docs/palette.md](docs/palette.md) shows them all, with the pairs that can be read; `nix run path:.#palette` writes its tables again:

| interface | how it gets them |
|---|---|
| the desktop: GTK, Qt, GNOME Shell, Noctalia and its login screen, Luciole, terminals, the console | `modules/stylix.nix` builds a base16 scheme from the file, the accent in `base0D` |
| the `ephemeral` command, with the screens of `ephemeral setup`, `ephemeral apps` and `ephemeral shares` | `scripts/ephemeral/internal/style`; `style_test.go` fails if it differs from the file |
| the `gum` menus in the other shell commands | the prelude (`modules/packages/_prelude.nix`) sets gum's colours and `colour_*` from the file |
| the installer's screens and the ISO's console | the installer reads the file from the config release it pins; its `theme_test.go` checks the screens |
| the boot splash, wallpapers, icons and wordmark | `assets/wallpaper.svg` and `modules/branding/` |
| the Ephemeral panel | Noctalia's theme roles, which come from the desktop's scheme, and the warning and success colours, which have no role there; the `noctalia-plugin` check compares them with the file |
| the Ephemeral app | libadwaita's named colours, which Stylix sets, and the state icons' colours from the file (`modules/desktop/app/_package.nix`) |
| the focused window's border on niri and Umbriel | the accent from the file, in `niri.nix` and `umbriel.nix` |

Exceptions: Plasma's colours come from the wallpaper through Matugen, so its Ephemeral wallpapers give a violet close to the site's. GNOME's accent setting shows blue, since it can't name this lavender.

## Rules

- **No colour of its own.** A new screen uses a token. If none fits, add one to the file with the site value it comes from, and say why in its `site` field.
- **What each colour means:**
  - the lavender accent: the brand, the selected row, focus, keys and actions;
  - blue: the second accent, and information;
  - amber: a warning, or something to check;
  - red: something wrong, or about to be erased;
  - green: checked and fine. Green is the one colour the site doesn't have, since it never reports a check.
- **Say which kind of not-yes it is.** Unknown, waiting, left out and partial each have their own word. None of them is green, and none of them reads as done.
- **One filled button in an area**, for what people most likely came to do. A selected filter beside it is outlined.
- **What needs doing comes first**, then the state, then the reference. A problem shows its fix without a click.
- **Never colour alone.** Every state also has a glyph or a word (✓ ! ✗ ?, "kept", "wiped"), so it reads without colour, on the Linux console, and in a log.
- **Text in the terminal's own colour.** The accents carry the look; a fixed text colour can't be read on a light terminal. The token file has a light variant of each colour that carries text, in true colour and in 256 colours. The `palette` check measures the pairs.
- **Type:** IBM Plex Sans for the interface and JetBrains Mono for code, as on the site. Noto covers the scripts and symbols Plex lacks.
- **Restraint.** Thin rules instead of boxes, no animation that waits on the user, nothing that only works in true colour.
- **Words:** commands are named `ephemeral <command>`, as `ephemeral --help` lists them; the older `ephemeral-<command>` names work but aren't what to show people.

## The snowflake

There are two drawings of it, both from the geometry in `assets/wallpaper.svg`. Keep that file's lines as they are: the splash, the boot menu, fastfetch and the wallpapers find their parts by line.

- **Neon**, for the wallpapers, the splash and the user picture.
- **The mark**, solid and coming apart at the right, as on the site. `_snowflake.nix` draws it for the icons and the panel's button. At 48 px and below it has no loose pixels, and it stands on a dark tile wherever the background isn't ours.

It comes apart to the right; on an upright screen, Dissolve does it downward. It isn't stretched, turned, outlined or put on a busy picture, and as artwork it has at least one arm's width of space around it. Icons fill their box.

To see all of it:

```bash
nix build path:.#art-previews   # the wallpapers and icons on sheets, and the social previews
nix build path:.#wallpapers     # every wallpaper at 1920x1080, 3840x2160, 3440x1440 and 1440x2560
```

Both come out the same every time: no network, no dates, and the fonts from the lock file. `docs/images/wallpapers.png` and `icons.png` are copies of the first one's sheets, so copy them again after a change.

## Checking a change

1. `nix build path:.#checks.x86_64-linux.branding` finds an icon that came out empty, filled in or invisible.
2. Look at it at its real size, in a VM (`nix run path:.#vm`), with 150% text and high contrast on GNOME, and at 80×24 in a terminal: dark, light, `NO_COLOR=1`, and the Linux console.
3. Screenshots in the docs are from a VM, with made-up accounts and nothing hidden or added.
