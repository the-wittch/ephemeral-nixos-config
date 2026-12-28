# Design

The website, [ephemeral-nix.sh](https://ephemeral-nix.sh), is where the look comes from. Everything else takes its values from there rather than having its own.

## Where the values are

[`modules/branding/tokens.json`](modules/branding/tokens.json) has the site's colours, the few departures from them, and the two typefaces. Each interface reads it, or is tested against it, so changing a colour is one edit:

| interface | how it gets them |
|---|---|
| the desktop: GTK, Qt, GNOME Shell, Noctalia and its login screen, Luciole, terminals, the console | `modules/stylix.nix` builds a base16 scheme from the file, the accent in `base0D` |
| the `ephemeral` command, with the screens of `ephemeral setup`, `ephemeral apps` and `ephemeral shares` | `scripts/ephemeral/internal/style`; `style_test.go` fails if it differs from the file |
| the `gum` menus in the other shell commands | the prelude (`modules/packages/_prelude.nix`) sets gum's colours and `colour_*` from the file |
| the installer's screens and the ISO's console | the installer reads the file from the config release it pins; its `theme_test.go` checks the screens |
| the boot splash, wallpaper, snowflake and wordmark | `assets/wallpaper.svg` and `modules/branding/` |
| the Ephemeral panel | Noctalia's theme roles, which come from the desktop's scheme, and the warning colour, which has no role there; the `noctalia-plugin` check compares it with the file |

## Rules

- **No colour of its own.** A new screen uses a token. If none fits, add one to the file with the site value it comes from, and say why in its `site` field.
- **What each colour means:**
  - the lavender accent: the brand, the selected row, keys and actions;
  - blue: the second accent;
  - amber: a warning;
  - red: something wrong;
  - green: done. Green is the one colour the site doesn't have, since it never reports a check.
- **Never colour alone.** Every state also has a glyph or a word (✓ ! ✗ ?, "kept", "wiped"), so it reads without colour, on the Linux console, and in a log.
- **Text in the terminal's own colour.** The accents carry the look; a fixed text colour can't be read on a light terminal. The token file has a light variant of each colour that carries text.
- **Type:** IBM Plex Sans for the interface and JetBrains Mono for code, as on the site. Noto covers the scripts and symbols Plex lacks.
- **Restraint.** Thin rules instead of boxes, no animation that waits on the user, nothing that only works in true colour.
- **Words:** commands are named `ephemeral <command>`, as `ephemeral --help` lists them; the older `ephemeral-<command>` names work but aren't what to show people.
