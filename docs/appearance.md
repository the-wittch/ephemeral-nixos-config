# Dotfiles and appearance

## Dotfiles

Each file in `modules/dotfiles/` sets up one program in Home Manager: zsh with autosuggestions and syntax highlighting, git, starship, zoxide, neovim and ghostty, plus yazi (`y`), btop, fastfetch, atuin, fzf, bat and tealdeer with `extras`. Change them from your own modules, as shown in [Customizing](customizing.md#your-own-modules). When Home Manager has to replace a file that's already there, it renames the old one to `<name>.hm-backup` first. `$EDITOR` is neovim, or VS Code (`code --wait`) when it's picked in `ephemeral apps`.

![A new Ghostty window with extras: fastfetch, with btop and areofyl's fetch spinning below it](images/terminal.gif)

## Theme

Stylix applies the site's palette to GTK and Qt apps, GNOME Shell, Noctalia on niri and Umbriel with its login screen and the Luciole file manager, the console and the dotfiles above: the near-black violet background, the lavender accent, and the site's blue, amber and red. The colours come from `modules/branding/tokens.json`, which the `ephemeral` commands and the installer use too. The lavender sits where Stylix's targets look for an accent, so a terminal's "blue", such as `ls` uses for folders, is lavender as well. Plasma takes its colours from the wallpaper instead (see [Plasma](#plasma)). Fonts are the site's: IBM Plex Sans, with JetBrains Mono for code, and Noto behind them for the scripts and symbols Plex doesn't have. The cursor is Catppuccin Mocha Dark.

Before 6.7.0 the theme was [Catppuccin Mocha](https://catppuccin.com) with Noto Sans. To have it back:

```nix
{
  flake.modules.nixos.pc =
    { lib, pkgs, ... }:
    {
      stylix.base16Scheme = lib.mkForce "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
      stylix.fonts.sansSerif = lib.mkForce {
        package = pkgs.noto-fonts;
        name = "Noto Sans";
      };
    };
}
```

[Palette](palette.md) lists every colour, and how to change one.

Any other [base16 scheme](https://github.com/tinted-theming/schemes) works the same way.

That works, but Nix has to build `base16-schemes` before it can evaluate the rest of the system. This repo avoids that by building its scheme from the token file, in `modules/stylix.nix`; you can copy a scheme's colours inline the same way.

When a dotfile here takes the place of one a program wrote, that one is kept beside it as `.hm-backup`. Only the newest is kept.

Some Stylix features are switched off:

- Its package overlays rebuild GNOME Shell and a few libraries from source on every update. Without them the GDM login screen isn't themed, but it is still dark.
- The VS Code target replaces `settings.json` with a read-only file. Turn it back on with `stylix.targets.vscode.enable = lib.mkForce true` in `flake.modules.homeManager.base`.
- The browser target sets a Chromium/Brave policy, which locks the theme colour and shows "managed by your organization".
- Setting the wallpaper on every login, so that one you pick yourself sticks.

### On a light terminal

The commands use darker colours when the terminal is light. They can't ask every terminal, so they go by `COLORFGBG`, which some terminals set. Where they guess wrong, say so in your shell's environment:

```bash
export EPHEMERAL_THEME=light   # or dark
```

`NO_COLOR=1` turns colour off, for these commands and most others. Nothing needs it to be read: every state has a symbol or a word too.

## Plasma

On the full system, Plasma is set up with [plasma-manager](https://github.com/nix-community/plasma-manager) in `modules/desktop/plasma-home.nix`:

- [Krohnkite](https://codeberg.org/anametologin/Krohnkite) tiles windows, starting in three columns. `Meta+F` floats or tiles a window, `Meta+\` cycles the layouts, and Steam always floats. `Meta+H`, `J` and `K` move the focus, but `Meta+L` locks the screen, as it does elsewhere in Plasma; KWin's own `Meta+Alt+Right` moves the focus right. Turn it off in System Settings, Window Management, KWin Scripts.
- The colours come from the desktop wallpaper. [matugen](https://github.com/InioX/matugen) makes a dark colour scheme from it at login and again whenever you pick a new wallpaper. With several, it's the one on the current activity's first screen. A plain colour or a slideshow leaves the colours as they are. For Ephemeral's own violet, pick one of the [Ephemeral wallpapers](#wallpaper): the colours are made from it, so they're close to the other desktops' rather than the same. Pick another picture to change them again. Fonts and the cursor are the same as everywhere else.

Settings plasma-manager doesn't set stay yours to change in System Settings.

## The Ephemeral app

On the full system, GNOME and Plasma have an app for what the [panel](#niri-and-umbriel) does on niri and Umbriel. Open Ephemeral from the app menu. It has four pages:

- **System** starts with what needs attention: the checks `ephemeral doctor` can run without your password, and what to do about each problem. Below are what's kept, wiped and waiting for a rebuild, the last snapshot and the last scheduled backup. It brings a file back from a snapshot, updates the machine and opens the other commands.
- **Kept** checks any path you type or choose, and lists what the config keeps by the module that says so ([Checking a path](persistence.md#checking-a-path-in-the-app-or-the-panel)).
- **Wiped** lists what the next reboot removes. It only looks when you press **Look Now**. A file you pick there shows the `keep.nix` entry for it, to copy.
- **Apps** adds and removes your apps ([Apps](features.md#apps)). **Review…** lists everything a rebuild will change, and Apply is in there. If the list changed since you looked, it shows the new one first.

`Ctrl+1` to `Ctrl+4` switch pages, `Ctrl+F` searches the page, `Ctrl+K` finds an app and `Ctrl+R` reads the page again. The menu has the rest. Right-click the app's icon for `ephemeral tui` in a terminal, which it takes the place of in the app menu.

The app never asks for your password. What needs it opens in a terminal, in the one `$TERMINAL` names or else one it finds, and the command asks there. The app doesn't know when that command is done, so it reads the picks, files, backups and the path you checked again each time you come back to its window; **Refresh** does the rest. It does nothing while it's closed, except finish saving a pick.

To leave it out and have `ephemeral tui` in the app menu again:

```nix
{
  flake.modules.nixos.pc.ephemeral.app.enable = false;
}
```

## niri and Umbriel

Windows open and close the way the boot splash's snowflake does: a closing window turns into small squares, which shrink and fade in a random order within a fifth of a second, and an opening one gathers out of them. Both compositors run the same shader, from `modules/desktop/dissolve/`.

The file manager is [Luciole](https://github.com/noctalia-dev/luciole), Noctalia's own, rather than Nautilus. It opens folders and is the Open and Save dialog for apps that ask the desktop for one. On the full system it takes its colours from the shell. GNOME's image viewer, PDF reader, text editor and archive manager are there for the files you open from it.

To have the compositor's own animations back, put this in `~/.config/niri/local.kdl`:

```kdl
animations {
    window-open {}
    window-close {}
}
```

or this in `~/.config/umbriel/local.toml`:

```toml
[animation.windows_in]
effect = ""

[animation.windows_out]
effect = ""
```

The border of the focused window is lavender, in place of the compositors' blue. For another colour, on niri:

```kdl
layout {
    focus-ring { active-color "#7fc8ff"; }
}
```

and on Umbriel:

```toml
[colors.border]
focused = "#7aa2f7"
```

Both files are read after Ephemeral's settings, so anything in them wins.

Windows open at the screen's full width, with the bar and the gaps around them still showing, and Mod+R cycles one through a third, a half and two thirds. Fullscreen is Mod+Shift+F on niri and Mod+F on Umbriel. To have them open at half the width, as both do by themselves, put this in `~/.config/niri/local.kdl`:

```kdl
layout {
    default-column-width { proportion 0.5; }
}
```

or this in `~/.config/umbriel/local.toml`:

```toml
[layout.scrolling]
default_extent_fraction = 0.5
```

On the full system, the wallpaper's snowflake in Noctalia's bar opens the Ephemeral panel. The control centre is the button next to it. The panel has four tabs:

- **System** sums up what `ephemeral doctor` finds, with what to run about each problem, and shows the last snapshot and the last scheduled backup. A box brings a file back from a snapshot ([Snapshots](features.md#snapshots)).
- **Kept** lists what survives a reboot. Type a path at the top to check any file: whether it's still there after a reboot, and whether the scheduled backup has it ([Checking a path](persistence.md#checking-a-path-in-the-app-or-the-panel)).
- **Wiped** lists what the next reboot removes, with the `keep.nix` entry for keeping any of it. It looks when you open the tab, and without your password it can't look everywhere; **Full scan** can. While the previous boot's files are still on the disk, **View previous boot** shows them ([After a reboot](persistence.md#after-a-reboot)).
- **Apps** adds and removes your apps ([Apps](features.md#apps)).

The buttons at the bottom open a terminal, where `ephemeral update` and the other commands ask for your password when they need it. The panel reads what it shows when you open it, so it does nothing in the background. If you've rearranged the bar's right-hand side in Noctalia's settings, your arrangement wins and the snowflake isn't in it; add it from the bar's widget list.

## Boot splash

The screen that asks for the disk passphrase is drawn from the wallpaper: its snowflake gathers out of drifting pixels at boot, sheds a few and glitches now and then while it waits, and breaks up into pixels again once you've typed the passphrase, and at shutdown. Each character you type shows as a small snowflake. The colours are the website's. It's the same on every desktop and both profiles, and it's built from `assets/wallpaper.svg`, so it follows a change to the wallpaper.

If it ever fails to load, the boot falls back to a plain text prompt, and the passphrase works the same. To use another theme instead, see [Changing the boot splash](#changing-the-boot-splash) below.

### Changing the boot splash

nixpkgs has a pack of about 80 themes, `adi1090x-plymouth-themes`:

```nix
{
  flake.modules.nixos.pc =
    { lib, pkgs, ... }:
    {
      boot.plymouth = {
        theme = lib.mkForce "rings";
        themePackages = [ (pkgs.adi1090x-plymouth-themes.override { selected_themes = [ "rings" ]; }) ];
      };
    };
}
```

Some themes don't show the passphrase dots clearly. `nix run path:/persist/etc/nixos#vm` shows a theme's animation, but not its passphrase prompt, since the VM's disk isn't encrypted.

## Boot menu

The Limine menu shows for 3 seconds at start-up. It sits in a mostly see-through box over the wallpaper's snowflake and navy, with its version line and key help in the wallpaper's neon. The snowflake is drawn at 900 by 900 pixels in the middle of the screen and never scaled, so it stays sharp and the right shape on any screen, a dock's included. The line under the selected generation names the config release and the kernel, and when it was built. To change the look, set `boot.loader.limine.style` in a module of your own; the transparency is the first byte of `graphicalTerminal.background`, and the box's distance from the screen's edges is `graphicalTerminal.margin`, in pixels.

## User picture

The snowflake from the wallpaper is the default user picture on the login screen and in the desktop's user settings. It's only filled in when there's no picture yet, so one you pick yourself stays.

## Wallpaper

![The six wallpapers, by name: Signature, Minimal, Ambient, Dissolve, Monochrome and Light](images/wallpapers.png)

Signature is the default on GNOME (desktop, lock screen and login screen), on niri and Umbriel, and on the Plasma login screen. An update never changes the one you've picked. On the full system the other five are installed next to it:

| | for |
|---|---|
| Ephemeral Signature | the default, with the name on it |
| Ephemeral Minimal | a small snowflake on near-black, quiet behind windows |
| Ephemeral Ambient | the colours alone |
| Ephemeral Dissolve | the snowflake to one side, coming apart |
| Ephemeral Monochrome | greys only |
| Ephemeral Light | a light desktop |

To pick one:

- **GNOME:** Settings, Appearance, Background.
- **Plasma:** System Settings, Wallpaper. Plasma's desktop starts with its own.
- **niri and Umbriel:** the picture button in the bar shows your Pictures folder. For these, set the folder in Noctalia's wallpaper settings to `/run/current-system/sw/share/backgrounds/ephemeral`.

They're 3840×2160. For an ultrawide or an upright screen, `nix build github:the-wittch/ephemeral-nixos-config#wallpapers` makes each at 1920×1080, 3840×2160, 3440×1440 and 1440×2560, and leaves them in `result`. Signature is cut to fit those shapes; the others are laid out again for each.

`assets/wallpaper.svg` is Signature, and the others are drawn from its snowflake when the system is built, by `modules/branding/_wallpaper.py`. Signature is at `/run/current-system/sw/share/backgrounds/ephemeral/wallpaper.png`, and the others are beside it by name, such as `minimal.png`.

## Icon

![The app icon, the user picture and the symbolic icon, at each size, on dark and light](images/icons.png)

The app menu, the dock and the Ephemeral app have the snowflake on a dark tile, without its loose pixels at 48 px and below so it stays clear. The panel's button is the same shape in the bar's own colour, and icon themes that recolour symbolic icons can use `ephemeral-symbolic`.

## Credits

The snowflake is the "NixOS Logo" by [Simon Frankau](https://github.com/simon-frankau), [Tim Cuthbertson](https://github.com/timbertson) and [Daniel Baker](https://github.com/djacu) (maintained by the [NixOS Marketing Team](https://nixos.org/community/teams/marketing/)), from [NixOS/branding](https://github.com/NixOS/branding), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). It has been recoloured, and drawn coming apart into squares.
