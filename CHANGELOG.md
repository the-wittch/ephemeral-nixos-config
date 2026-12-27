# Changelog

Breaking changes are listed first in each release, with what to do about them. Releases before 6.0.0 are in [HISTORY.md](HISTORY.md).

## 6.10.6

### Changed

- `ephemeral update` waits for the next boot when the config keeps a path that has files in it already. Switching live put an empty folder over them until the reboot, and if a program wrote to it before then, the old files weren't copied to `/persist`.
- When moving to a new release fails, `ephemeral update` puts `flake.nix` and `flake.lock` back, so the machine stays on the release it runs. Before, it was left pinned to the new one, and `ephemeral doctor` said it was on the newest release.
- `ephemeral doctor` says when the last scheduled backup finished and warns when that's three days ago or more, or never. It also warns when the running system's packages are over a month old, whatever the newest release is.
- `ephemeral shares`, `ephemeral dns` and `ephemeral pass settings` offer to make the config folder yours first, as `ephemeral setup` does. They used to stop half way when it still belonged to root.
- After restoring a kept system folder, such as `/persist/var/lib/bluetooth`, `ephemeral snapshot restore` says it takes a reboot.

- `usePassSettings` gives a warning: it goes away in the next major version. Copy what's in `settings.from-pass.json` into `settings.json`. The Proton Pass SSH agent doesn't use it and stays as it is.
- Releases may be deleted once they're 90 days old. A machine that pins one still builds.

### Added

- `ephemeral dns --from-pass` takes the Control D resolver id from Proton Pass.

### Fixed

- `ephemeral setup` shows your current choices again. Pressing enter through it could turn off encrypted DNS and the extra shell tools, and turn OpenSnitch back on. If you've run it before, check `encryptedDns`, `extras` and `useOpenSnitch` in `settings.json`.
- `ephemeral setup` offers the battery charge limit on laptops that have one. The question never came up.
- A failing disk now shows a notification. smartd noticed it, but only wrote it to the journal.
- A scheduled backup skipped on battery no longer counts as the last finished one in `ephemeral persistence` and the Ephemeral panel.
- `ephemeral pass settings` leaves `settings.from-pass.json` as it was when Proton Pass can't be read. It used to write an empty one.
- OpenSnitch lets the daily check for a new release through. It gave up before anyone could answer the prompt.
- The Latin American keyboard layout (`latam`) and variants with capitals, such as German `T3`, are accepted.
- [Backups](docs/backup.md) is right about what isn't in a backup, how to add it, and how to get everything back after a reinstall, also with only the Borg repository. [When something breaks](docs/troubleshooting.md) covers a full disk.

## 6.10.5

### Fixed

- On niri and Umbriel, apps that ask for your password to run as root, such as GParted, now get a password prompt. Noctalia's own authentication agent was off, and nothing else answered, so they failed with "No authentication agent found".

## 6.10.4

### Changed

- nixpkgs and the other inputs updated to 2026-12-21.
- Syncthing Tray builds from nixpkgs again, so the patch that fixed its tests is gone.

## 6.10.3

### Changed

- On a machine with a desktop, `ephemeral update` now waits for the next boot whenever nixpkgs changes, as it does in the weekly releases. A new nixpkgs brings new glibc, PAM, Qt and Mesa at once, and switching to them live can crash apps that are already open or leave a locked screen unable to check your password. Changes to your own config and config-only releases still switch straight away, and servers without a desktop switch as before. `ephemeral update --previous` waits in the same cases.

### Added

- `ephemeral update --now` switches straight away even when it would otherwise wait for the next boot.
- After a live switch that brings a new kernel, `ephemeral update` says the kernel starts at the next reboot. A switch never changes the running kernel.

## 6.10.2

### Fixed

- `ephemeral update` no longer crashes VS Code, Brave, Steam and other apps using the GPU when an update brings new graphics drivers. Swapping the drivers while those apps ran took them down, and the panel and sound restarting at the same time made it look like the whole desktop had crashed. Like a change of desktop, it now makes the new system the one for the next boot and asks you to reboot. `ephemeral update --previous` does the same when it goes back to other drivers.

## 6.10.1

### Changed

- nixpkgs updated to 2026-12-15.

### Fixed

- Syncthing Tray builds again. Qt 6.12.1 leaves passwords out of URLs in error messages, which broke one of its tests; this applies upstream's fix to the test until nixpkgs has it.
- `ephemeral dns` puts a new Control D id in use straight away when Control D is already on, by restarting the resolver. Before, it said to run `ephemeral update`, which can't download anything while the old id doesn't answer.
- `ephemeral doctor` says when there's a network but names don't resolve, so updates can't download, instead of calling the machine offline. It only looks when GitHub didn't answer.
- [When something breaks](docs/troubleshooting.md) has a way to get names resolving again for one boot, so DNS can be changed with a rebuild.

## 6.10.0

### Added

- The previous boot's `/` is kept until the next boot, and never more than a day, so a file that should have been kept can still be copied out: `sudo ephemeral doctor previous` lists what that boot wrote, and `sudo ephemeral doctor previous copy PATH DEST` copies it. `ephemeral doctor` says until when it's there, and `ephemeral.keepPreviousRoot = false` deletes `/` at every boot as before. See [Persistence](docs/persistence.md#after-a-reboot).
- The Ephemeral panel on niri and Umbriel shows what `ephemeral doctor` finds wrong, each with its hint, under Health on the System tab. While the previous boot's files are still on the disk, the Wiped tab says until when, with a button that lists them in a terminal.
- `ephemeral doctor --json --offline` doesn't look up the newest release, so it needs no network; the panel runs it that way. `--json` also gives `previous_root_until`.

### Changed

- The changes in releases before 6.0.0 moved from CHANGELOG.md to [HISTORY.md](HISTORY.md). `ephemeral update` reads both, so a machine further behind still sees every Breaking section on the way.

### Fixed

- `ephemeral doctor --fix-root-reset` exited with an error after making `root-blank`, and left the top of the disk mounted on `/mnt/ephemeral-btrfs` until the next reboot. The fix itself worked.
- The welcome notice at the first login could fail, and show as a failed service, when the desktop's notifications came up more than 5 seconds after the session, as Noctalia can on niri and Umbriel. It now waits up to a minute for them, and otherwise tries again at the next login.

## 6.9.0

### Added

- `ephemeral doctor --json`: the same checks for scripts, each with its status, message, hint and details. The fields are in [When something breaks](docs/troubleshooting.md).

## 6.8.1

### Changed

- The boot screen shows a small snowflake for each character of the disk passphrase or TPM PIN, in place of a dot.

## 6.8.0

### Added

- **Ephemeral** in every desktop's app menu, with the wallpaper's snowflake as its icon. It opens the `ephemeral tui` menu in your terminal, and searching for "update", "apps", "backup", "snapshot" or "doctor" finds it.
- A desktop notification when a newer release is out, once per release. It checks GitHub once a day and installs nothing; `ephemeral update` does that. `systemctl --user mask ephemeral-update-notify.timer` turns it off.
- `"batteryChargeLimit"`: stop charging the battery at that percentage, on laptops whose firmware lets the kernel set it. `ephemeral setup` offers 80% and 60% there, and `ephemeral doctor` says whether the battery took it. See [Laptops](docs/features.md#laptops-and-fingerprint-login).
- **LAVD scheduler** in `ephemeral apps` under System: `scx_lavd`, the sched-ext CPU scheduler CachyOS recommends for laptops and gaming, on the stock kernel. `scxctl` switches to another or stops it.
- With Secure Boot on, firmware updates install: fwupd's EFI program is signed with this machine's key at every boot. Before, BIOS updates were staged and then refused by the firmware at the reboot.
- `ephemeral doctor`, run with sudo, says when the disk's passphrase or TPM PIN changed after the last LUKS header backup, which then still opens with the old passphrase. Backups made before this release can't be compared; make a new one to have it checked.
- `ephemeral backup setup` shows how to give its key append-only access, and [Backups](docs/backup.md#against-something-with-root-on-this-machine) explains why: whatever gets root on the machine can otherwise delete the backups too.

### Changed

- The clock is set with chrony over NTS, from Cloudflare, Netnod and PTB, instead of plain NTP, which anyone on the network can answer. The NixOS pool only counts when it agrees with them. On a network that blocks NTS, the clock runs on the hardware clock until the next one.
- io_uring is limited to root. It has been one of the kernel's largest sources of privilege escalation bugs, and programs that try it fall back to ordinary reads and writes. [Troubleshooting](docs/troubleshooting.md) shows how to turn it back on for one that doesn't.
- TCP uses BBR with the `fq` queue, and the swap and reclaim settings suit zram: swappiness 100, no read-ahead from swap, and earlier, smaller reclaim steps.
- Rebuilds run at idle priority, so an update compiling something doesn't slow the desktop down.
- A service that won't stop holds up a shutdown for 20 seconds at most, instead of 90.
- On niri, windows open at the screen's full width, as on Umbriel.
- The snowflake replaces the ghost: on the bar button and in the Ephemeral panel, and Noctalia's plugin list shows a snowflake too. The control centre button is Noctalia's own again.
- `ephemeral tui` waits for Enter after a command that took over the window, so its last lines, an error included, can be read before the menu comes back. The persistence explorer, a full-screen program of its own, goes straight back.
- With Control D, the server name includes the hostname (`<id>-<hostname>.dns.controld.com`), so Control D shows the machine by name. It shows up there as a new device once.
- On NVIDIA laptops, the card's memory is kept across suspend, saved to `/var/tmp` on the disk. Without it, a Wayland session often came back black or with broken windows. This hasn't been tried on an NVIDIA laptop yet.
- [Other VPNs](docs/features.md#other-vpns-and-proxies) explains why a work VPN's internal names don't resolve with encrypted DNS on and how to fix it for one connection, and that there's no kill switch.

## 6.7.1

### Changed

- On Umbriel, windows open at the screen's full width, with the bar and gaps still showing, instead of half of it. Mod+R cycles through narrower widths, and [Appearance](docs/appearance.md#niri-and-umbriel) shows how to have half back.

## 6.7.0

### Added

- The Ephemeral panel adds and removes apps. Add and Remove change `apps.json` as `ephemeral apps add` and `remove` do; an app with a warning shows it and asks first; Apply opens the rebuild in a terminal. In Noctalia's launcher, `/app` and part of a name finds an app, and Enter adds or removes it. [Apps](docs/features.md#apps) has the details.
- The panel's System tab shows when the scheduled backup last finished, or that it isn't set up.
- Bringing back a file or folder from a snapshot on the full system with niri or Umbriel: right-click it in the file manager and choose **Scripts → Restore from a snapshot**, or type its path on the panel's System tab. Either opens `ephemeral snapshot restore` in a terminal with the snapshots that have it.
- The panel's Wiped tab has **Keep…** on each path: it shows the `keep.nix` entry for that path or its folder, with its owner and mode filled in, ready to copy. [Keeping things across reboots](docs/persistence.md) has the whole file.
- The panel's Snapshots section shows when the last snapshot was taken, and warns when there hasn't been one for three hours, though they're hourly, with a button to run `ephemeral doctor`, which says why. A small root service reads the snapshots' dates every 15 minutes into `/run/ephemeral-snapshots/snapshots.json`; the snapshots themselves stay root-only.

### Changed

- The desktop takes the website's look instead of Catppuccin Mocha: its near-black violet background and lavender accent in GTK and Qt apps, GNOME Shell, Noctalia with its login screen, Luciole, the terminals and the console, and IBM Plex Sans as the interface font (JetBrains Mono stays for code, and Noto covers what Plex doesn't). Plasma keeps taking its colours from the wallpaper. The colours come from one file, `modules/branding/tokens.json`, which the `ephemeral` command is now tested against and the installer can read from the release. A terminal's "blue", as `ls` uses for folders, is the lavender accent. [Appearance](docs/appearance.md#theme) shows how to have Catppuccin Mocha and Noto Sans back.
- The `gum` menus in `ephemeral apps`, `ephemeral setup` and the SMB and Control D setup use the same colours, instead of `gum`'s own pink.
- The first-hour guide and the first-login notification point to `ephemeral` and `ephemeral apps`, as the rest of the docs do, instead of `ephemeral-help` and `ephemeral-apps`, which still work.
- A path you start keeping keeps what's in it. At the next boot, before the old `/` is wiped, what was written there is copied to `/persist`, so there's no need to copy it by hand first. It only fills an empty or missing place on `/persist`, never overwriting what's kept, and it works after a crash or power cut too. `journalctl -b -u rollback` lists what it copied.
- The panel's Wiped tab groups paths by folder, closed until you open one. Caches, crash dumps and the files NixOS writes into `/etc` at every boot are folded away behind **Show them**, without Keep…, since keeping one of NixOS's own breaks the next rebuild. "Its folder" isn't offered for `/etc`, `/var`, `/var/lib` and the like.

### Fixed

- `ephemeral doctor lost`, and the panel's Wiped tab, no longer list `/.root-reset`, the marker the reset itself writes at every boot.
- On niri and Umbriel, Signal and Element keep their keys in the login keyring too, as VS Code and the browsers have since 6.5.1. Both now start through a small wrapper that adds the setting, so neither is rebuilt from source.
- `ephemeral report` lists only the settings that help with a bug, named one by one, so a setting added later stays out of it. Your SSH keys and custom DNS servers show as a count; before, the keys and their comments were in the report, as were the time zone and the custom DNS servers.
- The persistence explorer and `/etc/ephemeral/kept.json` give the random seed's real mode, 0600, instead of 0644. The file itself was always 0600; only what they said about it was wrong.
- The restore command `ephemeral backup save` prints runs `sudo -v` first, so sudo's password prompt and the file's passphrase prompt don't land on the terminal at the same time. [Backups](docs/backup.md#after-a-reinstall) puts the steps after a reinstall in an order that works: the saved file and a rebuild first, then your home folder, then your private repo, whose SSH key is in that home folder.

## 6.6.0

### Added

- On the full system, niri and Umbriel have an Ephemeral panel, opened from the ghost next to the snowflake in Noctalia's bar. It shows the release and desktop the machine runs, what it keeps across a reboot, what the next reboot wipes, and your apps, and its buttons run `ephemeral update`, `ephemeral doctor` and the rest in a terminal. If you've rearranged the right-hand side of the bar in Noctalia's settings, the ghost isn't added there; [Appearance](docs/appearance.md#niri-and-umbriel) says how to add it.

### Fixed

- Print Screen takes screenshots on Umbriel: Print for an area, Shift+Print for the whole screen and Alt+Print for a window.

## 6.5.1

### Fixed

- On niri and Umbriel, VS Code, Brave, Chromium and Obsidian keep their passwords and sign-ins in the login keyring, as they do on GNOME. They only look for it on desktops they know by name, so VS Code asked to use "weaker encryption" and Brave fell back to it without asking. If you said yes in VS Code, remove `"password-store": "basic"` from `~/.vscode/argv.json` and sign in again once. Signal and Element aren't covered yet: their packages can't be given the setting without rebuilding them from source.

## 6.5.0

### Fixed

- Changing the desktop, say from GNOME to Umbriel, no longer blanks the screen. `ephemeral update` switched to the new system live, which took away the running login screen's user and files while it kept going, so it crashed and the screen went blank; a reboot then came up on the old system. It now builds first, and when the login screen or the desktop changes, it makes the new system the one for the next boot and asks you to reboot. `ephemeral setup` rebuilds the same way, and `ephemeral update --previous` does too when the system it goes back to has another desktop. Each system now records its desktop in `/etc/ephemeral/desktop` for this.

## 6.4.0

### Changed

- niri and Umbriel use [Luciole](https://github.com/noctalia-dev/luciole), Noctalia's file manager, instead of Nautilus. It opens folders and is the Open and Save dialog for apps that ask the desktop for one, and on the full system it takes its colours from the shell. GNOME's image viewer, PDF reader, text editor and archive manager stay, for the files you open from it. NixOS 26.11 doesn't have Luciole yet, so for now it's built on each niri and Umbriel machine when the system updates, which takes 10 minutes or more; a later release takes it prebuilt once NixOS's cache has it.

## 6.3.0

### Changed

- Umbriel is the first desktop in the menus of the installer and `ephemeral setup`, so it's the one picked unless you choose another. Existing machines keep the desktop in their `settings.json`.
- On the full system, the niri and Umbriel login screen has Ephemeral's colours, wallpaper, font and cursor. It no longer offers other colour schemes.
- On niri and Umbriel, windows open and close the way the boot splash's snowflake does: a closing window breaks into small squares that shrink and fade, and an opening one gathers out of them. [Appearance](docs/appearance.md#niri-and-umbriel) shows how to have the compositor's own animations back.
- On the full system, the button that opens Noctalia's control centre is the wallpaper's snowflake, slightly glitched, in the bar's colour.

### Fixed

- On Umbriel, `~/.config/umbriel/local.toml` now wins over Ephemeral's own settings, such as its keybinds, as the comment in the config always said. Umbriel applies the file that includes others after them, so before, Ephemeral's settings overrode the same keys in `local.toml`.

### Added

- `ephemeral apps list`, `add`, `remove` and `apply` do what the picker does without its menus: list what's installed and what's waiting for a rebuild, pick or untick an app by name (one with a warning needs `--yes`), and rebuild. `ephemeral apps list --json` and `ephemeral-doctor lost --json` print the same for scripts. See [Apps](docs/features.md#apps) and [Keeping things across reboots](docs/persistence.md#for-scripts).

## 6.2.0

### Changed

- The apps that were Flatpaks in [the app list](docs/features.md#apps) are Nix packages now: Thunderbird, Pika Backup, Vorta, Remmina, Gear Lever, Lutris, Heroic, Prism Launcher, NewsFlash, Inkscape and Krita. They're built with the system, updated with it and rolled back with it, and they no longer depend on Flathub being reachable at login. Flatseal stays a Flatpak, as nixpkgs doesn't have it. At the first login after the update, each app's settings and data are copied from `~/.var/app` to where the native app looks, Thunderbird's profile included; the Flatpak is removed if `ephemeral apps` installed it, and its copy stays in `~/.var/app` until you delete it. A few things don't come across:
  - Passwords a Flatpak kept in its own keyring, such as Pika Backup's repository passphrase and Remmina's saved logins. The app asks for each once.
  - Vorta's settings: nixpkgs has Vorta 0.11.6, older than Flathub's 0.12, so they're left where they are rather than opened by an older version. To bring them anyway: `cp -a ~/.var/app/com.borgbase.Vorta/data/Vorta ~/.local/share/`.
  - Gear Lever's few settings. Its AppImages are in `~/AppImages` either way.
- Games from Lutris and Heroic run without the Flatpak's sandbox now, with the same access to your files as any other app.
- A Flatpak of one of these apps that you installed yourself, rather than through `ephemeral apps`, is left as it is. Pick the app in `ephemeral apps` to get the native one and have its data copied, then remove the Flatpak with `flatpak uninstall --user <id>`.

### Fixed

- The Proton Pass SSH agent comes back after `ephemeral update`. While the update restarts the keyring, `pass-cli` can't read its session for a few seconds, and the agent took that for logged out and stayed off, so SSH and signed commits failed with "Couldn't get agent socket" until the next login. It now asks again for up to half a minute first. Logged out, it's still skipped rather than failed.

## 6.1.0

### Changed

- NixOS 26.11: nixpkgs follows the stable `nixos-26.11` channel instead of `nixos-unstable`, and Home Manager and Stylix their `release-26.11` branches. Nothing in your own modules has to change, and no app goes back a version: Firefox and Thunderbird are on 161, Plasma 6.8.4 and GNOME 51.1. From now on the weekly releases bring security fixes and backports rather than new versions, and the config moves to each new NixOS release a few weeks after it's out. To stay on unstable, give your machine its own nixpkgs, as the [README](README.md#rebuild-and-update) shows.

## 6.0.0

### Breaking

- The handheld desktop is taken out, with everything that came with it in 5.3.0 to 5.6.0: Game Mode, unlocking the disk with the controller, the `handheld` and `steamRemotePlay` settings, Decky Loader and Proton-GE in the app list, and the 5.6.0 changes to snapshots, backups and `ephemeral update`. A machine with `"desktop": "handheld"` won't build on 6.0.0. Set `desktop` to `plasma`, `gnome` or `niri` first. `handheld` and `steamRemotePlay` left in settings.json only give a warning.

### Changed

- Backups leave out `~/.local/share/Steam` and `~/Games` whole again, saves included, as before 5.6.0. Copy the saves you care about somewhere backed up, or use Steam Cloud.
- `ephemeral update` switches straight away on every machine and doesn't take a snapshot of `/persist` first. The snapshots it took on 5.6.0 aren't cleaned up any more and stay until they're deleted: `sudo snapper -c persist list` shows them as "before ephemeral update", and `sudo snapper -c persist delete <number>` removes one.
- Game folders that 5.6.0 moved into subvolumes of their own stay as they are, still outside the snapshots.

