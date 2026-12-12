# Changelog

Breaking changes are listed first in each release, with what to do about them. Releases before 3.0.0 are on the [releases page](https://github.com/the-wittch/ephemeral-nixos-config/releases).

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

- The handheld desktop is taken out of releases while it's reworked, with everything that came with it in 5.3.0 to 5.6.0: Game Mode, unlocking the disk with the controller, the `handheld` and `steamRemotePlay` settings, Decky Loader and Proton-GE in the app list, and the 5.6.0 changes to snapshots, backups and `ephemeral update`. A machine with `"desktop": "handheld"` won't build on 6.0.0. Set `desktop` to `plasma`, `gnome` or `niri` first, or keep `v5.6.0` in `flake.nix` until the handheld desktop is back. `handheld` and `steamRemotePlay` left in settings.json only give a warning.

### Changed

- Backups leave out `~/.local/share/Steam` and `~/Games` whole again, saves included, as before 5.6.0. Copy the saves you care about somewhere backed up, or use Steam Cloud.
- `ephemeral update` switches straight away on every machine and doesn't take a snapshot of `/persist` first. The snapshots it took on 5.6.0 aren't cleaned up any more and stay until they're deleted: `sudo snapper -c persist list` shows them as "before ephemeral update", and `sudo snapper -c persist delete <number>` removes one.
- Game folders that 5.6.0 moved into subvolumes of their own stay as they are, still outside the snapshots.

## 5.6.0

### Fixed

- Installed games no longer stay on the disk for weeks after they're uninstalled or patched. `~/.local/share/Steam/steamapps` and `~/Games` were inside the hourly snapshots of `/persist`, which held on to every old copy for up to four weeks. At the next boot each is moved into a subvolume of its own, which snapshots leave out; the move copies with reflinks, so the games' data isn't written again and needs no space of its own. The space comes back as the snapshots taken before it expire.
- [Backups](docs/backup.md#whats-in-them) keep game saves: Steam's `userdata`, and the Windows user folders in Proton and Wine prefixes, where games without cloud saves keep theirs. Until now the whole Steam folder was left out.

### Changed

- Backups leave out the games installed in `~/Games` by Heroic and Lutris, keeping only the saves in their prefixes. They were backed up whole.
- [Handheld](https://github.com/the-wittch/ephemeral-nixos-config/blob/v5.6.0/docs/handheld.md#game-mode-and-the-desktop): `ephemeral update` builds the new system and uses it from the next restart, rather than switching under a running game. `ephemeral update --now` switches straight away.
- Handheld: Decky Loader isn't ticked by default any more. It runs as root, its plugins can too, and it opens Steam's debugging port to every program on the machine, which is a choice to make rather than a default. A handheld that has it keeps it.
- `ephemeral update` takes a snapshot of `/persist` before it changes anything, on the full profile. The last five are kept.

### Added

- A `handheld` setting says which handheld it is, `steamdeck`, `rog-ally`, `legion-go` or `other`, and the installer sets it from 3.15.0 on. A Deck no longer runs Handheld Daemon, which doesn't support it, and an Ally or a Legion Go gets the newest kernel nixpkgs has, for their drivers: the Ally's power limits need `asus-armoury`, new in Linux 6.19. An install from before has `other`, which works as before; set it and run `ephemeral update`.
- `ephemeral setup` lists the buttons a handheld can press for a TPM PIN before it asks for one.
- Handheld: if Game Mode stops within a minute three times in a row, the desktop comes up once instead, with a notification saying so, rather than a black screen coming and going.
- `steamRemotePlay` in [settings](docs/settings.md) opens the firewall for Steam Remote Play and game transfers between your own machines. Off by default.
- Proton-GE in the app list, installed with the system and updated with it, for Steam to pick per game.

## 5.5.1

### Changed

- [Handheld](https://github.com/the-wittch/ephemeral-nixos-config/blob/v5.6.0/docs/handheld.md): the controller's View and Menu buttons are called that, rather than Select and Start, and installing says how to type the passphrase with installer 3.14.1: Y to start, Menu to finish.

## 5.5.0

### Fixed

- Handheld: OpenSnitch is off, as without a desktop. Game Mode can't show its questions, so on the full profile it blocked Steam and everything else from connecting out.
- Handheld: the Steam Deck's controller unlocks the disk. Until its menu button was held it was a mouse and a few keys, and sent no button presses at the prompt. `hid_steam.lizard_mode=0` keeps it a gamepad; on the desktop, Steam makes it a mouse again.

### Added

- Handheld: the Apps screen offers Decky Loader, and Heroic, Lutris and Prism Launcher show up in Game Mode as non-Steam games. Heroic, Lutris and Decky Loader are ticked by default on a handheld, through a new `defaultOn` in the app catalog: an app ticked by default on the desktops it names only. Lutris also brings Battle.net, the EA app, Ubisoft Connect and the Rockstar Games Launcher, installed by Lutris the first time. See [Handheld](https://github.com/the-wittch/ephemeral-nixos-config/blob/v5.6.0/docs/handheld.md#launchers-and-decky).
- Handheld: the Ally's stick lights start as a rainbow.
- Handheld: Discover and Partition Manager on the desktop, as on Plasma.
- `handheld-input` is a package the installer uses, so a Deck or an Ally can be installed with its controller.
- `sandbox-eval` checks the handheld's services and the initrd's too.

## 5.4.0

### Fixed

- Handheld: Handheld Daemon's settings, such as the stick lights and the controller layout, are kept across reboots. They're in `/etc/hhd`, which was wiped at every boot.
- Handheld: a short press of the power button suspends, and a long one powers off. On the Steam Deck, where Handheld Daemon leaves the button alone, a press powered it off.
- Handheld: the desktop no longer locks the screen on its own or on waking, since its lock screen wants the login password, which the controller can't type there.

### Added

- Handheld: power limits (TDP) in Handheld Daemon's overlay on the ROG Ally. Its `acpi_call` module, which some other handhelds need for this, isn't loaded.
- Handheld: Steam starts in the background on the desktop, so the controller works as a mouse and Steam and X bring up its on-screen keyboard.

## 5.3.0

### Added

- A handheld desktop, in beta: `"desktop": "handheld"` starts a Steam Deck or ROG Ally in Steam's Game Mode, with Plasma as desktop mode, and the disk passphrase can be pressed on the controller at boot. Wired Xbox and PlayStation pads work at the prompt too. See [Handheld](https://github.com/the-wittch/ephemeral-nixos-config/blob/v5.6.0/docs/handheld.md).

### Changed

- Plasma's login screen keeps its state and theme only where it's on, so a desktop built on Plasma can do without it.

## 5.2.0

### Changed

- `,` (comma) and the package suggestions when a command isn't installed are on the full system by default, desktops and servers both, instead of with `extras`. `extras` keeps atuin, fzf, bat, tealdeer, yazi, btop and fastfetch.
- `jq`, `tree`, `rsync` and `lsof` are on every machine, with `git`, `curl` and the rest.

## 5.1.0

### Added

- `ephemeral`, one command for all the others: `ephemeral update`, `ephemeral doctor`, `ephemeral backup save` and the rest, as the [README](README.md#commands) lists, each running the command it names with the same options, questions and exit code. `ephemeral tui` is a menu of what's on the machine, and `ephemeral persistence` the explorer below. The old names, `ephemeral-update` and the rest, work as before. It's in the colours of [the site](https://ephemeral-nix.sh/), reads without colour, and uses the Linux console's own characters there.
- `ephemeral-doctor persistence` shows what survives a reboot. In a terminal it's an explorer of the whole file system, with the details of each path beside it: PERSISTENT, EPHEMERAL, MIXED, UNKNOWN, or UNVERIFIED when the config keeps it and it isn't set up that way, how it's kept, which module keeps it, and whether the scheduled backups read it. `--path` asks about given paths, `--summary` prints what's declared and set up as a tree, and `--json` is the same for scripts, with its fields in [Keeping things across reboots](docs/persistence.md#for-scripts). It only reads.
- `ephemeral-doctor persistence --audit` lists what isn't as the config says, as CRITICAL, WARNING, INFORMATIONAL or UNKNOWN, each with what it saw and what to do, and exits 1 when something is CRITICAL: a kept path that isn't mounted, its copy on `/persist` gone, `/` not from the subvolume that's reset, an owner or mode that isn't the config's, a mount from `/persist` nothing declares, and kept paths the backups don't read, besides what `audit` found before.

### Changed

- `ephemeral-doctor audit` is now `persistence --audit`, so it says more, and exits 1 when something is CRITICAL instead of always 0.
- `/var/lib/boltd` is kept with the mode `bolt.service` gives it, `0755`, instead of `0700`, which preservation set at every boot and the service changed straight back.
- `ephemeral-backup` could lose the passphrase you typed while it was still reading the files, so it asked again or waited. sudo hands what's typed on to the command it runs, here `tar`, which now reads nothing from the terminal.
- [When something breaks](docs/troubleshooting.md) has the steps to install the boot loader again from the installer USB, when the boot menu doesn't come up.


### Changed

- nixpkgs updated to 2026-11-21. It brings GNOME 51, Linux 6.18.64 and PipeWire 1.6.11, which fixes the login screen's PipeWire crashing at every login.
- GNOME 51 ships its Extensions app as a package of its own, which is left out, so Extension Manager stays the one app for extensions.
- Umbriel's terminal and lock keys use its new action syntax, `spawn <command>`; the old `spawn:<command>` stopped the build.
- The firewall check allows Podman's DNS over TCP as well as UDP on its container bridges, as nixpkgs now opens both.
- The weekly release starts at 06:17 UTC instead of 06:00, when GitHub delays or drops many scheduled runs.

## 5.0.0

### Breaking

- What's kept across reboots is set up by [preservation](https://github.com/nix-community/preservation) instead of impermanence, with preservation's own option. In your own modules, rename `environment.persistence."/persist"` to `preservation.preserveAt."/persist"`. `directories` and `files` keep their fields (`directory`, `file`, `user`, `group`, `mode`). A module that still uses the old name stops the rebuild with a message saying so.
- A kept folder now gets its owner and mode at every boot, root and `0755` unless the entry gives others. impermanence only set them when it made the folder. For a folder a service owns, give `user`, `group` and `mode` as it has them now (`ls -ld` shows them), or the service may lose access to it. `sudo ephemeral-doctor audit` suggests entries with them filled in. For a `DynamicUser` folder in `/var/lib/private`, add `configureParent = true; parent.mode = "0700";`, which replaces a separate tmpfiles rule for `/var/lib/private`. [Keeping things across reboots](docs/persistence.md) has examples.
- The update takes a reboot. A running system can't move from impermanence's mounts to preservation's, so switching to 5.0.0 straight away is refused, with nothing changed. `ephemeral-update` stops there, after asking about the new version, and its advice about going back can be ignored. Set the update up for the next boot instead, then reboot:

  ```sh
  nh os boot path:/persist/etc/nixos --hostname nixos
  systemctl reboot
  ```

  To go back afterwards, pick the previous entry in the boot menu; `ephemeral-update --previous` would switch back on the running system, which has the same problem. A folder added to the list later is kept from the next reboot.

### Changed

- `/etc/machine-id` is a link to `/persist/etc/machine-id`, made in the initrd, and a new machine gets its id there on its first boot, as preservation's first-boot setup does. `/var/lib/systemd/random-seed` is a link too. `/home` and `/var/lib/nixos` are mounted in the initrd, so users keep their uid and their home folder is in place before NixOS sets them up.
- The kept folders that belong to a service user keep that owner: the Plasma and Noctalia greeters' (`0750`), colord's, fwupd's and systemd-timesyncd's. `AccountsService` keeps `0775` and Docker's folder `0710`.
- The two activation scripts that set `/persist`'s folder modes and the home folder's owner are gone. preservation makes missing folders itself, and the home folder on `/persist` is a tmpfiles rule. Installs from before installer v3.7.3 that left `/persist/etc/nixos` readable by root alone are no longer fixed at boot; `ephemeral-update` says how to fix it if it can't read the folder.
- `ephemeral-doctor audit` suggests entries in the new form, with the folder's owner and mode when they aren't root and `0755`.

## 4.20.0

### Added

- Flatpak apps are updated once a week on the full system with a desktop, along with the runtimes they use, and runtimes nothing uses any more are removed. It runs at a random time in the week, only on mains power, and catches up after a week the machine was off. Nothing updated them before unless a software centre happened to be open. `ephemeral-doctor` says when the last update failed. `"flatpakUpdates": false` turns it off. [Flatpak](docs/features.md#flatpak) has more.
- An OpenSnitch rule lets `flatpak` reach Flathub, so installing the apps picked with `ephemeral-apps` and updating them no longer asks.

### Removed

- `useFlakePassCli`, the `pass-cli` downloaded from Proton's releases, and `update-pass-cli`. nixpkgs has the same version, so `pass-cli` always comes from there now. A `settings.json` that still sets it gets a warning to delete it; nothing else changes.

## 4.19.0

### Changed

- Syncthing's web page asks for a password. Before, anything that could reach 127.0.0.1:8384 could change what Syncthing shares, an app sandboxed by Flatpak included. Log in with your username and the password in `/persist/etc/syncthing/gui-password`, made the first time Syncthing starts after the update, and let the browser remember it. Syncthing Tray uses Syncthing's API key, so it isn't affected. OpenSnitch lets the start-up step that sets the password through Syncthing's API reach it on 127.0.0.1, so it doesn't ask about curl. [Syncthing](docs/features.md#syncthing) has more.
- `ephemeral-backup` also saves Syncthing's web page password.
- The secret check in CI catches more: GitHub's other token types (`gho_`, `ghu_`, `ghs_`, `ghr_`), and DSA and encrypted private keys, the same as the check `ephemeral-update` runs before a rebuild.

## 4.18.0

### Added

- `ephemeral-apps` has a search: "Search all apps" at the top of its menu finds apps by the start of any word in their name or description, across the categories, and adds the ones you tick.

### Changed

- The Security category is split in two: Passwords, for Bitwarden, KeePassXC and age, and Security testing, for the penetration-testing tools. Picked apps stay picked.
- `ephemeral-apps` shows the categories in the same order as the installer, which now both read from the config.
- A machine without a desktop gets the terminal apps ticked by default (htop, ripgrep, dig and the WireGuard tools), as the installer already ticked them. It got none before.
- Shorter lines in the desktop and install-type menus, so they fit an 80-column screen: the headless choice is now just "None".

### Fixed

- `ephemeral-apps` on a machine without a desktop offered every app and showed Firefox and VLC ticked, though they're never installed there. It now offers the terminal apps only, as the installer does.
- `ephemeral-apps` showed 10 lines of its category menu, so "Review and save" and "Quit without saving" were on a second page. The menu is now tall enough for all of them.

## 4.17.0

### Added

- Scheduled backups with borgmatic, every 6 hours, as root: your home folder, `/persist/etc` and the Secure Boot keys, without caches and what can be fetched or built again. They go to a Hetzner Storage Box, BorgBase, another machine over SSH, or a disk. `backup-setup` makes root's SSH key, keeps the passphrase root-only in `/persist/etc/borg`, typed or from Proton Pass, and writes the repositories to the gitignored `backup.json`. A module can back up more through `ephemeral.backup.patterns`. Nothing changes until `backup-setup` has been run. [Backups](docs/backup.md#scheduled-backups) has the details.
- `ephemeral-doctor` says when scheduled backups are missing their passphrase or key, or the last one failed.
- `ephemeral-backup` also saves `backup.json` and the scheduled backups' passphrase and key, which a restore needs.

## 4.16.0

### Added

- Servers. `"server": true` turns SSH on for the public keys in the new `sshKeys` setting, on every network, keys only, and turns sleep off. It works with a desktop, or with the new `"desktop": "none"` for a machine with no screen, which leaves out the desktop, sound, Flatpak, the boot splash, the default apps and OpenSnitch. After a reboot, `ssh -p 2222 root@<server>` asks for the disk passphrase, over Ethernet, with a host key of its own, sealed to the TPM when Secure Boot is on. [Servers](docs/servers.md) has the details.

## 4.15.0

### Added

- `ephemeral-restore <path>` brings back a file or folder, in your home folder or anywhere on `/persist`, as it was in one of the hourly snapshots. It lists the snapshots that have it, with their dates, and moves what's there now aside first, so a restore can be undone.
- The Orca screen reader on niri and Umbriel, as GNOME and Plasma already have it. On niri, Super+Alt+S starts it. [Features](docs/features.md#accessibility) covers the accessibility settings on each desktop.
- [Security notes](docs/security.md#changing-secrets) say how to change each secret: the login password, the disk passphrase, the TPM PIN, SSH keys, and the rest.
- [Features](docs/features.md#virtual-machines) lists ways to run something that's gone again when you stop it: `distrobox ephemeral`, `podman run --rm`, QEMU's `-snapshot` and the VM of your own config.
- OpenVPN, OpenConnect and strongSwan in `ephemeral-apps`, under Utilities, for VPNs set up in the desktop's network settings. [Features](docs/features.md#other-vpns-and-proxies) also says how to set a proxy.
- ROCm OpenCL in `ephemeral-apps`, under System, for compute on AMD graphics. [Features](docs/features.md#gpu-compute) covers NVIDIA too, containers included.
- [Features](docs/features.md#reaching-the-machine-from-your-other-devices) shows how to turn SSH on for Tailscale only, with keys, to reach or fix the machine from another device.

## 4.14.5

### Changed

- The boot menu's line under the selected generation names the config release instead of the nixpkgs version and commit: `NixOS Zokor 4.14.5 (Linux 6.18.58), built on …`. `nixos-version` still shows the nixpkgs version. The system's store path is named after the release too.

## 4.14.4

### Changed

- The boot menu shows only the snowflake, with its glow and glitches, at its own size in the middle of the screen, on the wallpaper's navy. Limine used to stretch the whole wallpaper to fit the screen without smoothing, so on a screen that isn't 16:9 the snowflake was pulled out of shape, with jagged edges. Now nothing is scaled, so it's sharp and the right shape on any screen.

## 4.14.3

### Changed

- The boot menu shows the wallpaper without its words, just the snowflake and the background, and drops the "EPHEMERAL NIX" title; Limine's version line is back in its place. The desktop wallpaper is unchanged.

## 4.14.2

### Changed

- The boot menu lets the wallpaper show through: its box is mostly transparent and further in from the screen's edges, with soft edges, and its title and key help are in the wallpaper's neon. [Dotfiles and appearance](docs/appearance.md#boot-menu) says how to change it.

## 4.14.1

### Changed

- On Plasma, `Meta+L` always locks the screen. Krohnkite asked for it too, to move the focus right, and which one got it depended on which asked first. KWin's own `Meta+Alt+Right` moves the focus right.

### Added

- `checks.docs-examples` loads every `nix` example in `docs/` into a GNOME machine on the full profile, so an example that uses a missing or renamed option fails CI.
- `check-links` checks the links between the docs, headings included; CI runs it on every change, docs-only ones too, and the installer runs it from the release it pins.
- `lib.mkFlake` takes `modules`, flake-parts modules to load besides the machine's `modules/` folder.

### Fixed

- [When something breaks](docs/troubleshooting.md) has the steps for a login that fails with the right password: writing the password hash again from the installer USB. The installer's troubleshooting pointed to steps that didn't exist.
- The security notes name OpenSnitch's boot guard among the services that run with most of the sandbox, and say which desktops lock with Super+Alt+L in one place.

## 4.14.0

### Changed

- The lock key on niri and Umbriel is Super+Alt+L, niri's own, and Super+L moves focus right again, as both desktops have it. GNOME takes Super+Alt+L too, beside its own Super+L. Plasma keeps Super+L only; there, Super+Alt+L switches the keyboard layout.

## 4.13.1

### Fixed

- Some firmware hides most of its variables from Linux, Secure Boot's included, and then `ephemeral-doctor` said Secure Boot wasn't reported, `ephemeral-setup` didn't offer the TPM PIN, and `ephemeral-update` said the keys couldn't be enrolled, all while Secure Boot was on. They now read what the firmware told the kernel at boot when the variables are missing. `ephemeral-doctor` says the revocation list can't be checked then, instead of calling it missing.

## 4.13.0

### Added

- `ephemeral-doctor` lists firmware updates that are waiting, with how to install them. With TPM unlock on, it also says that after a system firmware or dbx update, the boot may ask for the passphrase until the PIN is enrolled again. It only reads the list fwupd already downloads; nothing installs on its own, since a firmware update mustn't be cut off.

## 4.12.0

### Changed

- Super+L locks the screen on niri and Umbriel. It used to move focus to the window on the right, which Super+Right still does. On niri, Super+Alt+L locks too; it started swaylock, which isn't installed.
- niri gets its config from `/etc/niri/config.kdl`: niri's own defaults with the keys above, and `~/.config/niri/local.kdl` for your own changes. niri only reads it while `~/.config/niri/config.kdl` doesn't exist, and niri wrote that file at its first start. If you've used niri before, move any changes of yours from it into `local.kdl`, then delete it.

## 4.11.2

### Fixed

- Turning on `secureBoot` failed with "File is immutable" when the firmware kept its KEK or db after the PK was deleted, as the Secure Boot steps say to do. Linux marks those variables immutable, and sbctl won't write over them; the rebuild now clears that mark just before it enrolls the keys.
- With `secureBoot` on, `ephemeral-update` now says why it didn't put the keys into the firmware, instead of skipping that without a word: the firmware isn't in Setup Mode, or doesn't report Secure Boot at all. `ephemeral-doctor` tells the second case apart too. On Framework laptops, "Erase all Secure Boot Settings" causes it; [troubleshooting](docs/troubleshooting.md) has the fix.

## 4.11.1

### Fixed

- `ephemeral-doctor` could report that the disk has no TPM slot when it has one, `ephemeral-backup` and `luks-header-backup` could miss that the folder they write to is on the disk being backed up, and `smb-setup` could miss that a share label already exists. Each piped a command into `grep -q`, which stops at the first match; the command was then cut off, and that counted as a failure, so a match read as none.

## 4.11.0

### Added

- With Secure Boot on, the disk can be unlocked with the TPM and a short PIN. `ephemeral-setup` asks how to unlock it when the machine has a TPM 2.0 and Secure Boot is on, and enrolls the PIN; the passphrase stays, and the boot asks for it once the TPM won't unlock the disk, after enough wrong PINs to lock the TPM out among other things. The TPM is bound to the Secure Boot state (PCR 7), so it asks for the passphrase again after Secure Boot's keys or revocation list change; `ephemeral-setup` enrolls the PIN again. `"tpmUnlock"` in `settings.json` refuses to build without `"secureBoot"`. See [TPM unlock](docs/security.md#tpm-unlock).
- The boot splash says "TPM PIN" when it asks for the PIN.
- `ephemeral-doctor` reports TPM unlock that can't work: with Secure Boot off, or, run with sudo, without a TPM slot on the disk.
- A test that unlocks a LUKS root with a software TPM and a PIN, and with the passphrase after wrong PINs have locked the TPM out.
- Outputs for the installer, so it reads from the release it pins instead of keeping its own copies: `settings-contract`, a JSON file with what each setting may be, its default, which settings are on/off switches, and the menus (each desktop, NVIDIA driver, profile and DNS choice in order, with its name and description); `settings`, each machine's settings checked the way a rebuild checks them, without building the system; and the `wallpaper` and `welcome-logo` packages.
- CI fails when `docs/settings.md` doesn't describe a setting, or a row leaves out a value its setting can have.
- A test that runs `settings-from-pass` against a fake Proton Pass and checks it copies every key the settings loader takes from it.

### Changed

- What each setting may be is written once, in `modules/settings/_rules.nix`, and the menus once, in `_choices.nix`, which the allowed values come from. The schema, the Control D id check at boot, `controld-setup`, `settings-from-pass` and `ephemeral-setup`'s profile and DNS menus and its checks of DNS servers and the SSH vault name all take them from there.
- What `settings-from-pass` copies from Proton Pass is listed once, in `modules/settings/_pass-keys.nix`, which the settings loader reads too.
- The helper commands start with one prelude, `modules/packages/_prelude.nix`, which the script tests use too: the rules and menus as shell variables, then every file in `scripts/lib/`.
- The fastfetch logo and the installer's welcome logo come from one script, `modules/branding/_logo.sh`.
- The test machines for each desktop and profile follow from the menus, so a new desktop without them fails CI.
- `hostname` in `settings.json` is checked with NixOS's own rule for `networking.hostName` when the settings are read. A name NixOS would refuse now stops the rebuild with an error that names the setting, instead of failing later in the build.
- Every VM test and every CI step has a time limit of about three times how long it usually takes, so a test that hangs fails in minutes instead of running for up to an hour.

### Fixed

- The reset of `/` at boot deleted the old root before making the new one, so a failure in between left no root to boot. It makes the new one first now, and a failure at any step leaves a root that boots, with `ephemeral-doctor` reporting that it wasn't reset.
- `systemctl stop opensnitchd` sometimes left the network blocked: OpenSnitch 1.8.0 can crash while it stops, and the guard took that for a crash and held new connections out. A stop asked for lets traffic through now however the daemon exits; a crash still holds them out until it's back.

## 4.10.0

### Added

- `ephemeral-doctor` warns when Secure Boot is on but the firmware has no list of revoked bootloaders (dbx), which "Delete all keys" in the firmware setup also wipes. `fwupdmgr refresh && fwupdmgr update` puts it back.

### Removed

- The clean-up of systemd-boot's files and firmware entries from before v4.7.0. Every rebuild on v4.8.0 to v4.9.0 did it once Limine had started the machine. A machine that skipped those releases keeps them; they do no harm, and once it has started from Limine, `sudo rm -rf /boot/loader /boot/EFI/systemd /boot/EFI/nixos` removes the files, and the "Linux Boot Manager" entries can be deleted in the firmware's boot settings.
- The test of the update from systemd-boot, which booted v4.6.0 every time.

### Fixed

- `ephemeral-doctor` stopped partway if `/nix/var/nix/profiles` couldn't be read.

## 4.9.0

### Changed

- On the full system with OpenSnitch on, new outgoing connections are refused at boot until OpenSnitch is filtering, with the same rules as after a crash. Until now the network came up first, so for the first seconds of each boot nothing was asked about. If OpenSnitch doesn't start, the machine stays offline; `sudo nft destroy table inet opensnitch-down` lets traffic through until the next boot.
- That guard now lets DHCP and IPv6 neighbour discovery through, so the network can come up behind it.

### Fixed

- A weekly release could pick a version older than one released while it waited, as v4.6.1 did after v4.7.0. CI now fails such a pull request, and no tag older than the latest release is made.

## 4.8.2

### Fixed

- With `secureBoot` on, a rebuild from a chroot, such as a repair from the installer ISO, made new keys and signed Limine with them, because `/var/lib/sbctl` is only mounted from `/persist` on the running system. With Secure Boot on, the machine then didn't start. sbctl now reads and writes its keys on `/persist` directly, the signature is checked against the key there, and a rebuild with `/persist` not mounted stops.

### Changed

- [Secure Boot](docs/security.md#secure-boot) says to enter Setup Mode by deleting only the platform key where the firmware allows it. "Delete all keys" also removes the list of revoked bootloaders, which `fwupdmgr update` puts back.

## 4.8.1

### Fixed

- The systemd-boot cleanup left the "Fallback Linux Boot Manager" firmware entry, which newer systemd-boot adds beside its own and which pointed at a file the cleanup had removed. The next rebuild removes it. Only entries on this machine's boot partition are touched; one on another disk stays.

## 4.8.0

### Added

- Secure Boot, with `"secureBoot": true` in `settings.json`. It's off unless you turn it on, and it needs two visits to the firmware setup, before and after the rebuild: the steps are in [Secure Boot](docs/security.md#secure-boot). The keys are made on the machine, kept in `/persist/var/lib/sbctl` and saved by `ephemeral-backup`. Microsoft's keys and the firmware's own stay trusted. `ephemeral-doctor` says which step a machine is on.
- With `secureBoot` on, a rebuild stops if Limine isn't signed with this machine's key, so it never leaves one behind that the firmware would refuse.
- A test that turns `secureBoot` on after an update from the previous release, boots with Secure Boot enforced, also from the fallback path alone, and checks that Limine refuses a changed kernel.

### Changed

- systemd-boot's files (`/boot/loader`, `/boot/EFI/systemd`, `/boot/EFI/nixos`) and its "Linux Boot Manager" firmware entry are removed by the first rebuild after the machine has started from Limine. A machine that hasn't started from Limine yet keeps them as a way back.
- `/var/lib/sbctl` is kept on every machine, so that turning `secureBoot` on later has its keys on `/persist` from the start.
- The bootloader switch test now always starts from v4.6.0, the last release on systemd-boot, and checks that systemd-boot is only removed once Limine has started the machine.

## 4.7.0

### Breaking

- Machines boot with Limine instead of systemd-boot. **If a module of your own sets `boot.loader.systemd-boot.enable`, remove it**: the rebuild stops with "Only one bootloader can be enabled at a time" until you do. Other `boot.loader.systemd-boot` settings no longer do anything; most have a `boot.loader.limine` counterpart.

### Changed

- The next rebuild installs Limine and puts it first in the firmware's boot order. It's also copied to the path firmware falls back on, so it starts on firmware that loses its boot entries, or with the disk in another machine. The boot menu works as before: a key stops the 3-second countdown, and older generations are listed under the newest.
- systemd-boot's files and its firmware entry are left alone for now, as a way back if Limine doesn't start: pick "Linux Boot Manager" in the firmware's own boot menu. It only lists the generations from before the switch, and those stop working once they're more than 30 days old and cleaned up. A later release removes it.

### Added

- A test of the update from the previous release on a real boot partition, with firmware entries that survive a reboot: Limine has to come first in the boot order, boot this code, list the generations from before, and still start once every firmware entry is deleted. The disk test boots with no firmware entries at all, from the fallback path.

## 4.6.0

### Changed

- `ssh-pubs-from-pass` reads its vault from `passSshVault` in `settings.json`, the one the SSH agent serves, instead of always using `Personal`. `PASS_SSH_VAULT` and `--vault` still override it. It no longer needs Python.
- `ephemeral-setup`, `ephemeral-apps`, `controld-setup` and `smb-setup` stop with an error when there's no terminal to ask in. Before, they exited with 0 having done nothing, so a script running them couldn't tell.
- Every helper command exits with 2 on an option it doesn't know, before doing anything. `ephemeral-setup` and `ephemeral-passwd` exited with 1, `ephemeral-report` ignored it, and `ephemeral-backup`, `luks-header-backup` and `update-pass-cli` took it for a path or a version. `controld-setup`, `smb-setup` and `settings-from-pass` have `--help` now.
- `ephemeral-doctor --fix-root-reset` only goes ahead when its question is answered in a terminal.
- `ephemeral-apps` stops on a leftover `settings.nix`, as a rebuild does, instead of showing every desktop's apps.
- The root services this repo adds run with a system call filter, and Control D's also gets a private `/tmp` and no device access.

### Fixed

- A program running as any user could stop `/` from being reset at every boot, by making subvolumes in `/var/tmp` nested more than 64 levels deep, or inside a folder whose name has a newline. The reset read the list of subvolumes as text; btrfs now deletes them itself, at any depth and whatever they're named. `/persist` was never at risk, and `ephemeral-doctor` reported the failed reset.
- A rebuild copies `/persist/etc/nixos` into the Nix store, `.git` included, but the check for secrets there only looked at file names. It now also stops on a private key or token inside a file and on a token in a git remote URL. A secret committed and deleted again is still in `.git`, and still can't be seen; [Security notes](docs/security.md) says what to do.
- If `/` had never been reset since the install, `root-reset-check` skipped itself instead of failing, so `ephemeral-doctor` didn't say so. A missing reset marker now fails it.
- `ephemeral-backup` wrote to the encrypted disk itself when asked, though a reinstall erases it with everything else. It refuses that now, as `luks-header-backup` already did. A backup that's stopped partway is removed instead of left looking like a finished one.
- `settings.from-pass.json` could turn Control D off, so someone who could edit your Proton Pass settings item could send DNS back to the network unencrypted. It can still turn Control D on.
- When OpenSnitch's daemon crashed, every program could connect out until it restarted 30 seconds later, because its own rules let traffic past while nothing is listening. New connections out are now refused until it's filtering again, and it restarts after 2 seconds. Stopping it with `systemctl stop` still lets everything through.
- A pull request titled `release vX.Y.Z` would have been released when merged. Only a merge from the `release/vX.Y.Z` branch makes a release now.
- `ephemeral-apps` and `controld-setup` could leave a temp file behind when they failed, and an interrupted settings edit could leave one in `/persist/etc/nixos`, where the next rebuild would copy it into the store. Files in the flake are now replaced in one step, and the Control D id goes to its file from a pipe.

### Added

- Checks for the security rules in [ARCHITECTURE.md](ARCHITECTURE.md#security), each listed there: no open port, no SSH and no root password on any desktop or profile; every root service from `modules/` sandboxed; the firewall refusing traffic over IPv4 and IPv6 on a running machine; and a VM test of OpenSnitch against a second machine.
- The boot and profile-switch tests take their apps from the same place a real install does, so they can't drift from it again.

## 4.5.1

### Fixed

- The boot test now gets the apps ticked by default, as a real install does. On 4.5.0 it stopped at the Extension Manager check, so its last checks, the small-install boot, the upgrade test and the disk test didn't run; this release has all of them. Nothing changes on machines.

## 4.5.0

### Breaking

- On the full system, apps now come from `ephemeral-apps`. Steam, VS Code, Brave, distrobox, unrar, git-crypt and age no longer come with `"extras": true`. **If you had `extras` on and want them back, tick them in `ephemeral-apps` after updating**, or add their names to `apps.json`: `steam`, `vscode`, `brave`, `distrobox`, `unrar`, `git-crypt`, `age`. Until then the rebuild removes them. Your home folder keeps their settings and game libraries.
- `extras` is now just the shell tools: atuin, fzf, bat, tealdeer, yazi, btop, fastfetch, comma and command-not-found.

### Added

- Apps ticked by default: Firefox, VLC, 7-Zip, Syncthing Tray, htop, ripgrep, dig and the WireGuard tools, plus GNOME Tweaks and Extension Manager on GNOME, or Discover and Partition Manager on Plasma. They're installed unless you untick them, which `ephemeral-apps` saves as `-name` in `apps.json`. Firefox and the tools were built in before, so they stay through the update; VLC, 7-Zip and Syncthing Tray are new on machines that didn't have `extras`.
- Apps for one desktop are only offered and installed on that desktop.
- A Fonts category with common Nerd Fonts: JetBrains Mono, Fira Code, Hack, Meslo, CaskaydiaCove, SauceCodePro, Iosevka, Ubuntu Mono, Victor Mono, Commit Mono, Geist Mono, and the symbols on their own.
- [Leaving things out](docs/customizing.md#leaving-things-out): how to drop the desktop's own apps, services and shell tools from your own modules, with more examples in `modules/local/_example.nix`.

### Changed

- The small install keeps its fixed set of apps, as before.

### Fixed

- The restore command `ephemeral-backup` prints used `age`, which a fresh install doesn't have. It runs it with `nix run nixpkgs#age` now.

## 4.4.0

### Changed

- A boot splash of our own, drawn from the wallpaper and in the website's colours. The snowflake gathers out of drifting pixels at boot, sheds a few while it waits for the disk passphrase, and breaks up into pixels once it's typed, and at shutdown. A wrong passphrase brings it back with a note. It replaces Stylix's splash on the full profile and the plain or Breeze one on the small install, so every desktop and profile looks the same. [Dotfiles and appearance](docs/appearance.md#boot-splash) shows how to use another theme.

## 4.3.0

### Added

- Encrypted DNS without an account: `"encryptedDns"` can be `cloudflare`, `quad9` or `adguard`, and sends all DNS over TLS to that provider, on both profiles. `"custom"` uses your own servers from `"customDns"`, each as `address#name`, such as Mullvad's or one at home. `ephemeral-setup` asks which DNS to use, with the network's own as the first choice and "Other" for your own servers last, and Control D moved into that question. The default stays the network's DNS, so nothing changes on machines that don't set it.
- `encryptedDns` and `useControlD` can't both be on; the rebuild says which to turn off. `controld-setup` turns `encryptedDns` off when it turns Control D on.

## 4.2.0

### Added

- `sudo ephemeral-doctor audit` lists services whose data in `/var/lib` isn't kept, so they start over at every boot, and folders in `/persist/var/lib` nothing uses any more, like one left behind by an app you removed. It goes by what services tell systemd, so it can't catch everything.

### Fixed

- Battery history started over at every boot, so the desktops' battery charts only ever showed the current one. `/var/lib/upower` is kept now.
- The security notes now say what the wiped `/` doesn't protect against: malware that hides in the home folder, anything with root, and anything before the next reboot.

## 4.1.0

### Added

- `ephemeral-doctor` checks the machine and prints the command that fixes each problem it finds: whether `/` was wiped at this boot, failed services, free space on `/persist` and `/nix`, the last snapshot, a newer release, secret files in the config folder, and a missing LUKS header backup. `ephemeral-doctor kept` lists what's kept across reboots, `ephemeral-doctor lost` what the next reboot removes, and `sudo ephemeral-doctor --fix-root-reset` makes `/` reset again when it doesn't.
- `ephemeral-update --check` builds a change without switching to it, `--previous` goes back to the system before the last rebuild, `--list` shows the systems you can go back to with their config releases, and `--as-installed` rebuilds the system as it was installed.
- Before moving to a new release, `ephemeral-update` shows what changed since yours, from the changelog. For a new major version it names that in the question.
- `ephemeral-backup <folder>` saves what a reinstall needs and git doesn't keep, the settings files and the root-only secrets, in one file encrypted with a passphrase you pick.
- A notification at the first login says where to start, on every desktop.

### Changed

- The small install has `ephemeral-update`, `ephemeral-doctor`, `ephemeral-backup`, `ephemeral-report` and `luks-header-backup` too, and `ephemeral-help` lists only the commands a machine has.
- `ephemeral-report` includes what `ephemeral-doctor` found, the last lines of each failed service, and the systems you can go back to, and keeps user and host names out of every line.
- Every command that used to say `sudo nixos-rebuild switch --flake path:...` now says `ephemeral-update`, and so do the docs. The troubleshooting page uses the new commands, and says where to save a fix.

- More tests, so mistakes are caught before a release goes out:
  - every pull request evaluates each optional feature on its own and all together, checks that bad settings stay refused, runs `ephemeral-update` and `ephemeral-passwd` against fake commands, and checks the installer still evaluates against the change;
  - release pull requests also build every desktop, boot Plasma, niri and Umbriel to their login screen, and boot the new code on a `/persist` the previous release wrote;
  - the disk test checks the LUKS and btrfs setup itself (LUKS2, argon2id, the subvolumes, the mount options, `/boot` readable by root only), and that a subvolume made inside `/` is wiped too;
  - the boot test checks that every folder the config keeps survives a reboot, and the upgrade test switches back to the previous release afterwards;
  - the workflows are linted with actionlint and zizmor.
- `ephemeral-update` honours `FLAKE_DIR`, like the other commands.

## 4.0.0

### Breaking

- `settings.nix`, `settings.from-pass.nix` and `smb-shares.nix` aren't read any more, only their `.json` forms. If a machine still has one without the `.json`, the rebuild stops and prints the command that converts it. To check before moving, `ls /persist/etc/nixos/*.nix` should list only `flake.nix` and `hardware-configuration.nix`.
- The undocumented `flake.modules.nixos.dotfiles` is gone. Home Manager now turns on `flake.modules.homeManager.dotfiles` itself, so a machine flake that imported the NixOS one has to drop it.

### Added

- `ephemeral-passwd` changes your login password, on the small install too. It asks twice and only replaces `/persist/passwords/$USER` once it has a valid hash, so a typo or a cancelled prompt can't lock you out at the next boot as the old instructions could. The new password works straight away.

### Changed

- `ephemeral-update` and `ephemeral-setup` refuse to rebuild when `/persist/etc/nixos` has files that look like secrets, such as `*.key`, `*.pem`, `id_ed25519`, `.env` or a `passwords` folder. A rebuild copies the whole folder into the Nix store, where any user can read it, whatever `.gitignore` says. Move them to `/persist/etc/<name>`, owned by root with mode 600, or set `EPHEMERAL_ALLOW_SECRET_FILES=1` to rebuild anyway.
- On niri and Umbriel, the screen locks after 10 idle minutes, as Plasma and GNOME already do, and the config now sets Noctalia's lock before sleep instead of relying on its default.
- The Noctalia login screen no longer copies the shell's look by itself. The copy runs a helper as root, which the config allowed without your password. You can still copy it from Noctalia's settings, and it asks for the password now. The config sets the login screen's dark theme either way.
- The weekly release only brings in a new nixpkgs. The other inputs, such as Home Manager and Stylix, come in a separate monthly pull request that's read before it's merged, because their code runs as root on every machine.
- The release workflow keeps its GitHub token out of the repository checkout.
- Files moved so each feature has its settings, persistence and permissions in one place. Machines get the same packages, settings and kept folders as before.
- The permissions on the login password, the SSH host key, the Control D id and the SMB passwords are set by `systemd-tmpfiles` at every boot, in place of shell loops during activation. The boot test checks that files written with the wrong permissions are root-only after the next boot.
- Shared modules that need another one import it themselves, through `config.ephemeral.aspects`, which applies each one only once. Your own modules can do the same; [Customizing](docs/customizing.md#your-own-modules) shows how.
- A wrong value in `settings.json`, such as `"desktop": "kde"`, is reported with the allowed values and the file it's in, in place of "attribute 'kde' missing".

### Fixed

- The security notes now list every sandboxed service, the `docker` and `libvirtd` groups, and that the Control D resolver id is visible on the network.
- On the small niri and Umbriel installs, the login screen's state is kept across reboots, as on the full ones.

## 3.11.1

### Changed

- `root-reset-check` and `snapper-persist-setup` run in the same sandbox as the config's other root services: a read-only system, no network and no capabilities. `systemd-analyze security` rates them 2.8 instead of 9.6.

## 3.11.0

### Added

- `ephemeral-update` checks for a newer release before it rebuilds. If there is one, it links the changelog, warns when it's a new major version, and asks whether to move to it; on yes it changes the tag in `flake.nix`, updates the lock and rebuilds. Offline, or when GitHub doesn't answer within 5 seconds, it rebuilds what's pinned.
- When `/persist/etc/nixos` still belongs to root, `ephemeral-update` offers to make it yours, the way `ephemeral-setup` does. Say no and it uses `sudo` for the changes it makes there.

### Fixed

- `ephemeral-update` said "no flake at /persist/etc/nixos" on machines from installer v3.0.0 to v3.7.3, which left the folder readable only by root. Rebuilding with this release makes it readable again. Until a machine has this release, run `sudo chmod 755 /persist/etc/nixos` first.
- Umbriel showed its keybind cheatsheet at every login. It shows at the first login only now, and `Mod+/` opens it again.
- `ephemeral-apps` and `ephemeral-setup` said to tick with space, but their lists tick with `x`, as the line under them says. They say `x` now, like the installer.

## 3.10.0

### Changed

- A release comes out every Monday with the newest nixpkgs, so security fixes reach machines within a week instead of up to a month. The first Monday of the month updates every input, as the monthly release did.
- Releases are immutable: once published, a release's tag can't be moved. `gh release verify v3.10.0 -R the-wittch/ephemeral-nixos-config` checks one.
- More kernel hardening: freed memory is wiped (`init_on_free=1`), kernel caches aren't shared between object types (`slab_nomerge`), page allocation is randomised, the legacy vsyscall page is gone and debugfs is off. Expect a few percent slower on memory-heavy work. Very old binaries that need vsyscall won't run, and tools that read debugfs, such as `powertop`, lose those readings. [When something breaks](docs/troubleshooting.md) shows how to turn either back on.

### Fixed

- niri and Umbriel had no file manager, and on the full profile `~/Documents`, `~/Music` and the other home folders were never made. Both desktops now come with Nautilus, plus the apps GNOME has for opening what's in it: Loupe for images, Papers for PDFs, Text Editor, File Roller for archives and Calculator. Nautilus shows thumbnails for videos and PDFs and has the trash, network shares and phones. Folders, images, PDFs, text and archives open in these by default, rather than in VS Code or a browser.
- The home folders are made on both profiles and every desktop. Before, the full profile relied on GNOME and Plasma making them.

## 3.9.0

### Added

- `ephemeral-apps` has security and penetration testing tools under Security: Metasploit, Nmap, ZAP, Burp Suite Community (unfree), sqlmap, ffuf, Gobuster, mitmproxy, Hashcat, John the Ripper, SecLists, Exploit-DB, NetExec, Ghidra, radare2 and binwalk, plus Lynis to audit the machine itself. SecLists' wordlists are in `/run/current-system/sw/share/wordlists/seclists`. Nmap warns that with OpenSnitch on, you're asked about each host a scan reaches.

## 3.8.3

### Fixed

- Formatting a disk that already has the layout no longer fails: the `root-blank` snapshot is only made when it's missing. The new disk test found this.
- `ssh-pubs-from-pass` only reads SSH key items. Before, it opened every item in the vault, logins and notes included, while looking for public keys.
- `settings-from-pass` says when `settings.json` doesn't have `"usePassSettings": true`, since the rebuild ignores the file without it. The Control D id no longer passes through a temporary file.

### Changed

- A VM test installs the real disk layout and checks the wipe, what survives it, and the `root-blank` recovery steps in Troubleshooting.
- The README and appearance docs show an animated screenshot.

## 3.8.2

### Changed

- The README and the appearance docs show a screenshot of a new Ghostty window.

## 3.8.1

### Changed

- A new Ghostty window opens with fastfetch in boxed sections (System, Hardware, Desktop, Terminal), next to the wallpaper's glitchy snowflake drawn in colored characters with EPHEMERAL under it. Ghostty opens at 151×43 so both fit. The pre-rendered spin from 3.8.0 is gone.
- Troubleshooting shows how to make a missing `root-blank` again. The security notes now say what the unencrypted `/boot`, TRIM and the IOMMU do and don't protect against.

## 3.8.0

### Added

- Umbriel as a fourth desktop, with the Noctalia shell and greeter like niri. Set `"desktop": "umbriel"` in `settings.json`, or pick it in the installer. Your own Umbriel settings go in `~/.config/umbriel/local.toml`.
- Plasma on the full profile is set up with plasma-manager: Krohnkite tiles windows, and matugen makes the color scheme from the desktop wallpaper, again whenever the wallpaper changes. See [Plasma](docs/appearance.md#plasma).

### Changed

- Plasma no longer uses Stylix's Catppuccin colors; fonts and the cursor stay the same.
- The Ghostty splash is drawn from the official Nix snowflake: it spins once in its two blues above EPHEMERAL, then settles into the fastfetch logo beside the system info. areofyl's `fetch` is gone; its 3D shading broke the flake into specks. fastfetch now cuts long lines at the window edge instead of wrapping them.

## 3.7.0

### Added

- A Virtualization category in `ephemeral-apps`: virt-manager with a TPM and Secure Boot firmware for Windows 11 guests, VM Curator, and single-GPU passthrough for virt-manager VMs on desktops. See [Virtual machines](docs/features.md#virtual-machines).
- A System category, all off unless picked: profile-sync-daemon, ananicy-cpp with the CachyOS rules, and bpftune.
- RustDesk under Utilities.
- With `extras`, a new Ghostty window opens with the Nix snowflake and EPHEMERAL spinning in 3D next to the system info, until you press a key.

## 3.6.2

### Changed

- Zork lists your saves when you start a game, newest first. Enter continues the newest, a number loads that one, N starts a new game.

## 3.6.1

### Changed

- Zork has one entry in the app menu, which opens its menu. Set `programs.zork-nix.gameEntries = true` to list Zork I, II and III as well.

## 3.6.0

### Added

- Zork I-III in `ephemeral-apps`, under Gaming: the Infocom text adventures in cool-retro-term with an amber CRT look. It comes from [zork-nix](https://github.com/the-wittch/zork-nix); set `programs.zork-nix.phosphor`, `fullscreen` or `profile` in a module of your own to change the look.

## 3.5.0

### Added

- `root-reset-check` fails, and shows up in `systemctl --failed`, when `/` wasn't reset on this boot. The reset never stops a boot, so before this a broken one went unnoticed. The check starts from the second boot after updating.
- Backups and "what survives what" in the docs, plus CONTRIBUTING.md and SECURITY.md.

### Changed

- Thunderbolt approvals, the power profile and colour profiles survive a reboot.
- The full and small installs of each desktop share one module for what they have in common, so they can't drift apart. The systems they build are unchanged, apart from the niri fix below.
- The monthly release stops at its first step with a clear message when `FLAKE_UPDATE_TOKEN` has expired.
- The pinned pass-cli, used with `useFlakePassCli`, moves from 2.4.2 to 2.5.1.

### Fixed

- On the full niri profile, logging in didn't unlock the GNOME keyring, so apps that keep passwords in it asked for it again.
- A Proton Pass vault name in `settings.json` went unescaped into the login shell's environment, so one containing `"$(...)"` would run that command in every shell. Vault names can't contain quotes, `$`, backticks or backslashes now. Neither can the disk, swap size or timezone have anything a shell would act on. If a rebuild says a setting "is not of type", fix that value in `settings.json`.
- `settings.from-pass.json` could set any setting, not just the ones `settings-from-pass` writes. The rebuild now ignores the rest, so the file can't turn off OpenSnitch.
- `passSettingsVault` and `passSettingsItem` did nothing; `settings-from-pass` only read `PASS_SETTINGS_VAULT` and `PASS_SETTINGS_ITEM`. It now reads both settings, and the variables still win.
- `ephemeral-report` left your username in the error log it includes, though it says it leaves it out. Check reports you've already posted.
- The secret scanner missed newer OpenAI and Anthropic keys (`sk-proj-`, `sk-ant-`). It now catches them, and Tailscale auth keys too.
- The docs' way to turn Stylix's VS Code theming back on failed to build. It needs `lib.mkForce`.
- When the CHANGELOG already had an entry for the next version, the monthly release would have added a second heading for it.

## 3.4.0

### Changed

- Wi-Fi uses a different MAC address on each network, the same one every time you join it, so networks can't follow the laptop from place to place. Routers see it as a new device once; update any fixed IP or MAC filter you set for it. To keep the hardware address, set `networking.networkmanager.wifi.macAddress = "preserve"` in a private module.
- LLMNR is off. Local `.local` names still work through mDNS.
- The IOMMU is on and translates every device's memory access, so a Thunderbolt or USB4 device can't read memory it wasn't given. If a device stops working after the update, see [When something breaks](docs/troubleshooting.md) and open an issue.

### Added

- The app catalog is a package, `app-catalog`, so the installer can offer the same apps as `ephemeral-apps`.

## 3.3.1

### Fixed

- `$EDITOR` pointed at VS Code even without `extras`, which is what installs it. It's now neovim, and VS Code with `extras`.
- lazydocker works when `XDG_RUNTIME_DIR` isn't set, as under `sudo`.

## 3.3.0

### Added

- A Terminal category in `ephemeral-apps`: lazydocker, k9s, tmux, Zellij, Helix, NeoMutt, aerc, Browsh, Newsboat, WeeChat, cmus, VisiData, bottom, nix-tree and more. lazydocker works with the rootless Podman socket when Docker isn't installed.

### Changed

- lazygit moves from Development to Terminal. It stays picked if you had it.

## 3.2.1

### Fixed

- Stylix's `gnome-shell` source comes from GNOME's GitHub mirror instead of gitlab.gnome.org, which turns away CI runners with HTTP 406. Same commit, same system. The monthly release keeps the mirror on the version Stylix pins.

## 3.2.0

### Added

- `ephemeral-setup`, on both profiles: switch profile, turn the main options on or off, and rebuild.
- The installer (from v3.2.0) asks what to install and installs the full system by default; the README's Setup section is rewritten around that.
- An upgrade test: CI boots a machine on the previous release and switches it to the new code.
- A monthly patch release with updated inputs, merged and tagged on its own once the boot tests pass. It replaces the weekly lock-update PR.
- [The first hour](docs/first-hour.md), and a short list of limits in the README.
- The README is split: the overview stays, the reference moves to `docs/`, one topic per page.

### Fixed

- The full profile installed every package a machine flake defined, not just this repo's commands.

## 3.1.1

### Added

- A rebuild warning when `settings.json` turns on something the `minimal` profile ignores: `extras`, `useControlD`, `usePassSshAgent`, `useFlakePassCli` or apps in `apps.json`.

### Changed

- The README's Setup section is split into switching to the full profile and keeping the config in git.

## 3.1.0

### Added

- `useOpenSnitch` setting, on by default. `false` turns off the outgoing-connection prompts.
- A boot test for the minimal profile, and CI evaluation of every desktop on both profiles.
- README sections on keeping data across reboots and on how updates reach a machine.

## 3.0.0

### Breaking

- **chezmoi is gone.** Home Manager writes the dotfiles on every machine. `useChezmoi`, `chezmoiRepo` and `chezmoiRev` in `settings.json` still load, with a warning; delete them. Files chezmoi wrote stay where they are, and Home Manager renames any it replaces to `<name>.hm-backup`. `/persist/etc/chezmoi-repo` is no longer read and can be deleted.
- **Machine flakes use `lib.mkFlake`.** The old way (`flakeModules.default` plus eight `follows` lines) still works, but the new one is three lines. To switch, replace `flake.nix` in `/persist/etc/nixos` with:

  ```nix
  {
    inputs.ephemeral.url = "github:the-wittch/ephemeral-nixos-config/v3.0.0";
    outputs = inputs: inputs.ephemeral.lib.mkFlake { inherit inputs; root = ./.; };
  }
  ```

  then delete `modules/ephemeral.nix` (the file that imported `flakeModules.default`), run `nix flake lock` and rebuild. Your other files in `modules/` are loaded as before.

### Added

- `profile` setting: `minimal` is the small system the installer sets up, `full` is everything else. Existing machines default to `full` and don't change.
- `nix run .#vm` boots a machine's config in a throwaway VM, to try this repo or check a change before switching.
- `ephemeral-report` prints system details for a bug report, and the repo has issue templates.
- README sections on recovering from a broken rebuild, what's tested, and OpenSnitch blocking new connections.

### Changed

- The installer no longer carries its own copy of the modules; it installs the minimal profile from a release of this repo. `scripts/check-shared.sh` is gone.
