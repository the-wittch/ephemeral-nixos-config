# Ephemeral Nix Config

[![CI](https://github.com/the-wittch/ephemeral-nixos-config/actions/workflows/ci.yml/badge.svg)](https://github.com/the-wittch/ephemeral-nixos-config/actions/workflows/ci.yml)

**Rebuilt from nothing.** Each boot starts with a fresh `/`; your home folder and a short list of system paths are kept.

![The Ephemeral panel on its Kept tab. For ~/Documents it says: survives a reboot, yes; in the scheduled backup, no scheduled backup is set up](docs/images/panel-kept.png)

This is the NixOS config of a machine installed with [ephemeral-nixos](https://github.com/the-wittch/ephemeral-nixos), and where its updates come from. To install one, start there; this page is for afterwards.

[Website](https://ephemeral-nix.sh/) · [The first hour](docs/first-hour.md) · [All the docs](#documentation) · [When something breaks](docs/troubleshooting.md)

> [!NOTE]
> Ephemeral Nix is a solo passion project. I read every issue and get to each one as quickly as I can, but there's one of me, so there's no set response time.

## What stays and what goes

| | reboot | scheduled backup, once set up |
|---|---|---|
| your home folder | kept | yes, less caches and what you leave out |
| the config in `/persist/etc/nixos` | kept | yes |
| the paths the config lists, such as Wi-Fi networks and Bluetooth pairings | kept | only those under `/etc`, and Secure Boot's keys |
| installed programs, logs and `/boot` | kept | no; a rebuild brings the programs back |
| everything else on `/` | wiped | no |
| `/tmp` and `/run`, which are in memory | wiped | no |

What a boot wipes [can still be got back](docs/persistence.md#after-a-reboot) until the next boot, or for about a day, apart from what was in memory. To keep another path, [list it](docs/persistence.md#keeping-more). Kept isn't backed up: a kept file survives a reboot, not a broken disk, so set up [backups](docs/backup.md) too.

## Four desktops

| GNOME | Plasma |
|---|---|
| ![GNOME with the Ephemeral app on its System page](docs/images/desktop-gnome.png) | ![Plasma with the Ephemeral app saying a path in /var/lib doesn't survive a reboot](docs/images/desktop-plasma.png) |
| **niri** | **Umbriel** |
| ![niri with ephemeral persistence in a terminal, saying /home is persistent](docs/images/desktop-niri.png) | ![Umbriel with the Ephemeral panel on its System tab, with one warning](docs/images/desktop-umbriel.png) |

GNOME and Plasma stay the desktops you know, with the Ephemeral app added. niri and Umbriel are scrolling window managers with [Noctalia](https://github.com/noctalia-dev/noctalia-shell) as their shell, and the Ephemeral panel in its bar. `ephemeral setup` changes from one to another. There's also `none`, for a [server](docs/servers.md).

## Full or minimal

| | full, the default | minimal |
|---|---|---|
| the fresh `/`, encryption, backups, the firewall | yes | yes |
| the desktop | with the theme, dotfiles, and the Ephemeral app or panel | plain, with a browser and a media player |
| apps | from `ephemeral apps` | from modules of your own |
| hourly snapshots, OpenSnitch, Syncthing, extras | yes, or turned off | no |

`ephemeral setup` switches between them, and your files stay.

On the full system you get:

- Home Manager dotfiles: zsh, git, starship, zoxide, neovim and ghostty.
- Its own dark violet theme and fonts, the same as the website's, everywhere, through [Stylix](https://github.com/nix-community/stylix), with the snowflake as the default user picture.
- Hourly snapper snapshots of `/persist`, and desktop warnings when a disk starts failing. Backups to a storage box, BorgBase or a disk every 6 hours, once `ephemeral backup setup` has been run.
- OpenSnitch, Syncthing, Podman, Flatpak with Flathub, and scanning.
- Rebuilds through [nh](https://github.com/nix-community/nh), with a summary of what changed.
- `,` to run any program once without installing it, and the package to install when a command isn't there.
- Laptop extras (thermald, battery reporting, fingerprint login) when the hardware is there.
- Optional NVIDIA drivers, Tailscale, encrypted DNS (Cloudflare, Quad9, AdGuard, Control D or your own servers) and SMB mounts.

Apps come from `ephemeral apps`. It starts with an everyday set ticked (Firefox, VLC, 7-Zip, htop and a few more), and Steam, VS Code, Brave, Nerd Fonts and over 100 others are there to pick. `"extras": true` adds shell tools: atuin, fzf, bat, tealdeer, yazi, btop and fastfetch, which greets each new Ghostty window with the wallpaper's snowflake.

![A new Ghostty window with extras: fastfetch, with btop and areofyl's fetch below it](docs/images/terminal.gif)

fastfetch on a new Ghostty window, with btop (bottom left) and [fetch](https://github.com/areofyl/fetch) (bottom right, not included).

The installer asks about extras and offers the same apps. Anything else you don't want, including the desktop's own apps, can be left out in your own modules ([Customizing](docs/customizing.md#leaving-things-out)).

> **On the full system, outgoing connections are blocked until you allow them.** OpenSnitch asks when a program connects somewhere it has no rule for. An answer lasts until the next restart unless you pick a longer time in the prompt, and an update can make a program ask again. If an app can't connect, a missed or denied prompt is the likely cause: open OpenSnitch and check its Rules. `"useOpenSnitch": false` turns it off.

New here? Start with [the first hour](docs/first-hour.md).

## Limits

- x86_64 with UEFI, Secure Boot off for the install. It can be [turned on](docs/security.md#secure-boot) afterwards.
- The whole disk is wiped at install. No dual boot.
- One user per machine.
- Suspend works; hibernation doesn't.
- Installing needs the internet. Afterwards, a rebuild only needs it for what isn't on the machine yet, such as a new app or release; offline, `ephemeral update` rebuilds the release already pinned. Going back with `--previous` or the boot menu, and bringing files back from snapshots, work offline.
- The disk unlocks with a passphrase, or with the TPM and a PIN once Secure Boot is on ([TPM unlock](docs/security.md#tpm-unlock)).
- It's opinionated: its own theme, Ghostty and zsh by default. Changing them takes a module of your own ([appearance](docs/appearance.md)).

## Setup

The installer asks what you want and installs it: the full system with the options you picked, or a small install with a plain desktop. The machine's config is in `/persist/etc/nixos`: `settings.json`, `hardware-configuration.nix`, and a short `flake.nix` that pins a release of this repo.

### Change what's installed

```bash
ephemeral setup
```

It switches between the full system and the small install (`"profile": "full"` or `"minimal"`), asks for the desktop, the time zone, language and keyboard, the options you want (extras, OpenSnitch, the SSH agent, Tailscale, fingerprint login) and where DNS goes, then rebuilds. Enter keeps what's there, and only what you change is written to `settings.json`. After a small install, this is how you get the rest. Log out and back in when it's done.

`extras`, Control D, `sshAgent`, the apps in `apps.json` and SMB shares only apply to the full system; on the small install the rebuild warns that they're ignored.

To add or remove apps without touching Nix, run `ephemeral apps` and tick the ones you want. They're saved to `apps.json` and installed at the next rebuild.

### Keep it in git

```bash
cd /persist/etc/nixos
git init
git add -A
git commit -m "my machine"
```

Push it to a private repo. `settings.json` and `hardware-configuration.nix` are gitignored, so they stay on the machine; `ephemeral update` still sees them, and [`ephemeral backup save`](docs/backup.md) saves them, with the rest of the folder.

### Where do I change this?

Everything about the machine is in `/persist/etc/nixos`:

| file | whose | what it's for | how to change it |
|---|---|---|---|
| `settings.json` | written by the installer | name, desktop, language, options ([every key](docs/settings.md)) | `ephemeral setup`, or an editor |
| `apps.json` | optional | the apps you picked | `ephemeral apps`, or the app or panel |
| `smb-shares.json` | optional | network shares | `ephemeral shares` |
| `modules/keep.nix` | optional, yours | more paths to keep across reboots | write it, as [shown here](docs/persistence.md#keeping-more) |
| any other `modules/*.nix` | optional, yours | anything NixOS or Home Manager can do | write it, as in [Customizing](docs/customizing.md#your-own-modules) |
| `hardware-configuration.nix` | made by the installer | drivers and disks this machine needs | leave it, unless the hardware changes |
| `flake.nix` | written by the installer | which release of this repo the machine runs | `ephemeral update` moves it |

A change does nothing until `ephemeral update`; `ephemeral update --check` tries it without switching. To undo one, change the file back and update, or go straight back to the last system with `ephemeral update --previous`, which leaves the files as they are.

## Rebuild and update

```bash
ephemeral update
```

It rebuilds from `/persist/etc/nixos` and switches to the result, with readable progress and a list of what changed at the end. When the desktop changes, say from GNOME to Umbriel, it makes the new system the one for the next boot instead and asks you to reboot, since the running login screen can't be swapped out from under you. It does the same when the graphics drivers change, and on a machine with a desktop when nixpkgs changes, as it does in the weekly releases: glibc, PAM, Qt and Mesa come with it, and apps that are already open, such as browsers, VS Code and Steam, crash when those change under them, or a locked screen can't check your password. Changes to your own config and config-only releases still switch straight away, and so does everything on a server without a desktop. `--previous` waits for the next boot in the same cases, and `--now` switches straight away regardless. When a switch brings a new kernel, it says so; the running kernel only changes at a reboot. The same command takes you back when something goes wrong:

| | |
|---|---|
| `ephemeral update --check` | build a change without switching to it, to see whether it works |
| `ephemeral update --now` | switch straight away, even when it would wait for the next boot; apps that are open may crash |
| `ephemeral update --previous` | go back to the system before the last rebuild |
| `ephemeral update --list` | the systems you can go back to, with their dates and config releases |
| `ephemeral update --as-installed` | the system exactly as it was installed; your files stay |

`ephemeral doctor` checks the machine: that `/` was wiped, what failed, free space, snapshots, whether a newer release or firmware update is out, and each problem with the command that fixes it.

`flake.nix` pins a release of this repo:

```nix
{
  inputs.ephemeral.url = "github:the-wittch/ephemeral-nixos-config/v7.4.1";
  outputs = inputs: inputs.ephemeral.lib.mkFlake { inherit inputs; root = ./.; };
}
```

`ephemeral update` checks for a newer release before it rebuilds. If there is one, it shows what changed and asks whether to move to it, then changes the tag and updates the lock for you. It moves straight to the newest release, however many that skips; every release is tested moving from the one before it and from the first release of its major version. From an older major version, read the Breaking sections it shows before saying yes. Going back with `--previous` returns to the old system, but not to old data: what the newer one changed on `/persist`, such as a service's database moved to a newer format, stays changed. After an install, `/persist/etc/nixos` belongs to root; `ephemeral update` and `ephemeral setup` both offer to make it yours, so it can be edited and kept in git.

To do it by hand instead, change the tag, then:

```bash
nix flake update ephemeral --flake /persist/etc/nixos
ephemeral update
```

While the folder still belongs to root, the first command needs `sudo` in front.

Read [`CHANGELOG.md`](CHANGELOG.md) before a new major version; it lists what you have to change. Settings that were removed still load with a warning that says what to do.

A machine gets new packages, security fixes included, only with a new release here. A patch release comes out every Monday with the newest nixpkgs, once it passes the boot tests. The other inputs, such as Home Manager and Stylix, are updated once a month after I've read what changed upstream. This repo tracks the stable NixOS release, now `nixos-26.11`, with Home Manager and Stylix on their matching `release-26.11` branches, and moves to the next one a few weeks after it comes out in May or November. Between those, the weekly releases only carry fixes and backports. For newer apps sooner, give your machine its own nixpkgs, which replaces this repo's:

```nix
inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
```

and update it with `nix flake update nixpkgs --flake /persist/etc/nixos`. That combination isn't tested here, so try it with `nix run path:.#vm` first.

## Commands

`ephemeral` reaches all of them. In a terminal, `ephemeral tui` opens a menu of what's on the machine, and **Ephemeral** in the app menu opens the same in a terminal window. After each command it waits for Enter, so you can read what it said. `ephemeral --help` lists them:

| command | its own name | what |
|---------|--------------|------|
| `ephemeral update` | `ephemeral-update` | rebuild after a change and get new releases; `--check`, `--now`, `--previous`, `--list` and `--as-installed` as above |
| `ephemeral doctor` | `ephemeral-doctor` | check the machine and say how to fix what isn't right |
| `ephemeral persistence` | `ephemeral-doctor persistence` | what survives a reboot and what's backed up: an explorer in a terminal, and `inspect <path>`, `audit` and `export` |
| `ephemeral setup` | `ephemeral-setup` | switch between the full system and the small install, and turn the main options on or off |
| `ephemeral apps` | `ephemeral-apps` | pick apps by category or search for them, then rebuild |
| `ephemeral password` | `ephemeral-passwd` | change your login password |
| `ephemeral backup save <folder>` | `ephemeral-backup` | save the settings and secrets a reinstall needs, encrypted |
| `ephemeral backup setup` | `backup-setup` | set up scheduled backups of your home folder and the config, to a storage box, BorgBase or a disk |
| `ephemeral backup header <file>` | `luks-header-backup` | copy the LUKS header to a USB stick |
| `ephemeral snapshot restore <path>` | `ephemeral-restore` | bring back a file or folder as it was in an hourly snapshot |
| `ephemeral report` | `ephemeral-report` | system details to paste into a bug report |
| `ephemeral dns` | `controld-setup` | set or turn off the Control D resolver id |
| `ephemeral shares` | `smb-setup` | add or remove SMB shares |
| `ephemeral pass ssh-keys` | `ssh-pubs-from-pass` | write SSH public keys from Proton Pass to `~/.ssh` |

Each runs the command on the right, with its own options, questions and exit code, and the names on the right work as before. Most of them ask what to do; `--help` on one shows its options. The small install has `update`, `doctor`, `persistence`, `setup`, `password`, `backup save`, `backup setup`, `backup header` and `report`; the others say so, and that `ephemeral setup` adds them.

## Documentation

- [Try it in a VM](docs/vm.md)
- [The first hour](docs/first-hour.md): what to do right after installing
- [Features](docs/features.md): snapshots, encrypted DNS, SMB, NVIDIA, Proton Pass and the rest
- [settings.json](docs/settings.md): every setting
- [Customizing](docs/customizing.md): your own modules, and how this repo is organized
- [Dotfiles and appearance](docs/appearance.md): dotfiles, theme, wallpaper
- [Palette](docs/palette.md): the colours, for a theme or a picture of your own
- [Servers](docs/servers.md): SSH with keys and no sleep, with a desktop or none
- [Keeping things across reboots](docs/persistence.md)
- [Backups](docs/backup.md): what to copy off the machine, scheduled backups, and restoring after a reinstall
- [When something breaks](docs/troubleshooting.md): recovery, bug reports, what's tested
- [Security notes](docs/security.md): what it protects against and what it doesn't, and what it connects to
- [Working on this repo](docs/development.md): the checks, what blocks a release, and what's tested by hand
- [Architecture](ARCHITECTURE.md): how it's built, and the rules every change is checked against
- [Design](DESIGN.md): where the colours and type come from, and the rules for anything people see
