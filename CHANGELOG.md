# Changelog

Breaking changes are listed first in each release, with what to do about them. Releases before 6.0.0 are in [HISTORY.md](HISTORY.md).

## 7.4.1

### Changed

- The Minimal, Dissolve, Monochrome and Light wallpapers have their snowflake in the middle of the screen.

## 7.4.0

### Added

- Five more wallpapers on the full system: Minimal, Ambient, Dissolve, Monochrome and Light. The one you have stays. [Appearance](docs/appearance.md#wallpaper) says how to pick one on each desktop.
- The Ephemeral app and panel have the snowflake as their icon.
- [Palette](docs/palette.md), with the colours for a theme or picture of your own.
- On a light terminal, `EPHEMERAL_THEME=light` gives the `ephemeral` commands colours that read there. They also go by `COLORFGBG`.

### Changed

- The System page of the Ephemeral app and panel starts with what needs attention, and shows what to run about it.
- On niri and Umbriel, the focused window's border is lavender. [Appearance](docs/appearance.md) has the lines for another colour.
- `ephemeral doctor` colours its marks on a terminal.

### Fixed

- On niri, `Mod+T` opens Ghostty. It started Alacritty, which isn't installed.
- On niri and Umbriel, GTK apps have all their icons.
- On a light terminal, the answer that isn't selected can be read.
- On GNOME, the welcome notice no longer shows on the login screen too.

## 7.3.3

### Fixed

- `ephemeral doctor lost`, `previous` and `kept` stop with an error when the list of what's kept is missing or broken. `lost` and `previous`, and the Wiped page and tab, listed kept files as ones the next reboot removes.
- `ephemeral doctor previous` leaves out what that boot kept. It went by the running system's list, so a file you lost and then started keeping wasn't listed.
- A file with a line break in its name stays one entry in `ephemeral doctor lost`. It was listed as two paths, which could be another file's. Names that can't be shown on one line are written the way a shell reads them.
- A scan for wiped files that fails partway keeps what it found and says there may be more, and one that fails before it finds anything is an error. Both looked like a normal result, and with sudo like a complete one. `ephemeral doctor lost --json` has the reason in `incomplete`, and in `unlisted` how many files have a name that isn't valid text.
- Coming back to the Ephemeral app from a terminal asks about the path on the Kept page again even while an answer is on its way. The answer from before the change could stay.
- Apply in the Ephemeral app's **Review…** stays grey once nothing is left to apply.
- Apply in the Ephemeral panel reads the app list once more, as the app does. When it changed since, the panel shows the new list and waits for another click.
- Editing the path on the panel's Kept tab clears the answer for the one before it, and **Check** on a kept path puts that path in the box. The box kept the old one.

## 7.3.2

### Fixed

- Closing **Review…** in the Ephemeral app right after pressing Apply stops it. The rebuild still opened in a terminal.
- On GNOME, choosing a file whose name isn't valid text says so. The Ephemeral app kept showing the answer for the path before it.
- The Ephemeral app reads the path you checked again with **Refresh**, and when you come back from a terminal it opened. It kept showing the old answer.
- When the app list can't be read, **Review…** says why and can try again. Apply only went grey.
- Holding `Ctrl+R` in the Ephemeral app no longer starts the same check over and over.
- The search boxes in the Ephemeral app have a name for a screen reader.
- `ephemeral persistence` no longer leaves a folder in `/tmp` when it's stopped.

## 7.3.1

### Changed

- nixpkgs and the other inputs updated to 2026-12-28.

## 7.3.0

### Added

- GNOME and Plasma have an Ephemeral app on the full system, for what the panel does on niri and Umbriel: the machine's health, snapshots and backups, what's kept, what the next reboot wipes, and adding and removing apps. It takes the place of the menu entry that opens `ephemeral tui`, which is on the app's icon and in its menu. `ephemeral.app.enable = false;` leaves it out. [docs/appearance.md](docs/appearance.md#the-ephemeral-app) has more.
- The Kept tab of the Ephemeral panel checks a path: whether it survives a reboot, whether the scheduled backup covers it, and why. The Wiped tab's files can be checked the same way. [Keeping things across reboots](docs/persistence.md#checking-a-path-in-the-app-or-the-panel) has more.
- The panel searches what's kept and what's wiped, and the Apps tab shows installed apps, all of them or only what's waiting for a rebuild, with a list of what Apply will change.
- `ephemeral apps list --json` has each app's `state`, the desktop the list is for, and whether a change needs sudo. `ephemeral doctor --json` marks what only needs time as `waiting`, and `ephemeral doctor lost --json` counts what it found and takes `--limit`. A path in `ephemeral persistence export` has `keep`, its entry for `keep.nix` or why there's none.

### Changed

- The panel's System tab starts with a summary of the checks, each warning's hint opens on a click, and the buttons for updates and checks stay in view. The panel looks for wiped files when you open that tab, not each time it opens.
- `ephemeral apps add` in a terminal shows an app's warning and asks. In a script it still needs `--yes`.

### Fixed

- The panel gives a slow command a minute rather than 5 seconds. A long scan failed, and adding an app while another command was changing the picks could be cut off.
- The Wiped tab suggested keeping a folder as if it were a file when the system isn't in English.
- An app whose Flatpak didn't download is no longer shown as installed in the launcher.
- Adding an app from the launcher only offers to go past a warning when there is one, not after any error.
- The panel counts `/home` once, says when it couldn't read something rather than showing nothing or 0, and doesn't say all is well when some checks were left out.
- `ephemeral persistence inspect` says it can't tell about a path deep inside a folder only root can read. It said the path didn't exist.
- `ephemeral persistence inspect` and `export` follow the links on the way to a path. A file in `~/scratch` was called kept when `~/scratch` was a link to `/tmp`. A `..` after a link goes to the folder above what it links to, as it does for every other program.
- `ephemeral apps` no longer saves over your picks when it couldn't read them, or the app list, first.
- A share or disk mounted inside your home folder is one they can't tell about. They said it was declared as kept but not set up.
- Where a kept folder isn't mounted, a backup of the copy on `/persist` no longer counts as one of what's written there now.
- The Wiped tab counts the files NixOS copies into `/etc`, and `/etc/resolv.conf`, as made again, and has no **Keep…** for them. Keeping one stopped the next rebuild from replacing it.
- `ephemeral doctor` calls snapshots late after three hours, not in the first hour after a boot, as the panel does. It gave them two, so the two could disagree.
- A new machine's "/ hasn't been reset" is shown as something that only needs a restart, not as a warning to fix, in the panel.
- Warnings in the panel are amber, as everywhere else. They were blue.
- On Plasma, the colours follow the wallpaper Plasma starts with, and the others that come with it. Only a picture file worked. They follow the desktop's own picture, not the lock screen's or another activity's, and a name with a space or an accent works. The service that does it no longer fails at the first login.
- The panel's Apply waits until the list has what you just saved, and lists every change. It could apply picks that weren't in the list yet.
- An answer from a command with a field the panel can't read is shown as an error. It stopped the panel.
- `ephemeral doctor` no longer warns after every restart that there's no snapshot of `/persist` yet. It shows how old the last one is, also when that's from before the restart.

## 7.2.0

### Added

- `sshAgent` picks where `ssh` and `git` get your keys from: the desktop's own agent, Proton Pass, Bitwarden, 1Password, or one you run yourself at `sshAgentSocket`. `ephemeral setup` asks for it. [docs/features.md](docs/features.md#ssh-agent) has what each needs.
- Plasma has an SSH agent, OpenSSH's, as it was the only desktop without one. It starts empty; `ssh-add` adds a key.

### Changed

- `"usePassSshAgent": true` is `"sshAgent": "proton-pass"`. A machine that has it on keeps it, with a warning until you change the line; the next save in `ephemeral setup` does that too. Before you pin a release older than 7.2.0 again, put `usePassSshAgent` back: it doesn't know `sshAgent`.

## 7.1.0

### Added

- `ephemeral.noctalia.excludePackages`, for your own modules, leaves out apps that niri and Umbriel come with: Image Viewer, Document Viewer, Text Editor, File Roller and Calculator. [docs/customizing.md](docs/customizing.md) shows it with another PDF viewer in place of Document Viewer.

### Changed

- Luciole, the file manager on niri and Umbriel, is 1.3.0. Extracting an archive no longer replaces a folder that's already there, copying to NTFS, FAT or exFAT changes the characters they don't allow in names to `_`, and moving something within one SFTP, SMB or WebDAV share no longer downloads and uploads it again when the server can rename.

## 7.0.0

### Breaking

- `usePassSettings` and `ephemeral pass settings` are gone, and `settings.from-pass.json` isn't read any more. If you used it, copy its values into `settings.json`, take out `usePassSettings`, `passSettingsVault` and `passSettingsItem`, and delete the file. Where `usePassSettings` is on and the file has a value that `settings.json` doesn't, the update stops and lists what to copy, and the running system stays as it is; otherwise the rebuild gives a warning. The Proton Pass SSH agent, `ephemeral pass ssh-keys` and `ephemeral dns --from-pass` stay as they are.
- Control D is `"encryptedDns": "controld"` in `settings.json`, in place of `"useControlD": true`. A machine that has it on keeps it, with a warning until you change the line; the next save in `ephemeral setup` or `ephemeral dns` does that too. With another `encryptedDns` next to it the rebuild stops, as before. A module of yours that uses `ephemeral.settings.useControlD` needs `encryptedDns` in its place, as `useControlD` is no longer an option; neither are the three `ephemeral.settings` for Proton Pass above. Before you pin a release older than 7.0.0 again, put `useControlD` back: it doesn't know the new value.

## 6.12.0

### Changed

- `ephemeral setup` is one form instead of a row of questions. You can go back to any answer, one that's refused stays there with the reason next to it, and everything that changes is shown before it's saved. Leaving it at any point changes nothing. If something else changes `settings.json` meanwhile, it stops rather than mix the two.
- `ephemeral setup` asks for the resolver id when you pick Control D, so `ephemeral dns` isn't needed after it.
- `ephemeral apps` shows the categories and their apps next to each other, with how many are waiting to be added and removed. Searching can untick an app too, and stays open while you tick several.
- `ephemeral shares` is one form too, so a mistake in one field no longer loses the others. It shows which share a label replaces before it saves, and stops if something else changed the list meanwhile.

### Fixed

- On the small install with niri or Umbriel, GParted and other apps that ask for an admin password through `pkexec` failed with "No authentication agent found". Noctalia asks for it now, as on the full system since 6.10.5.

## 6.11.1

### Changed

- When what's in a newly kept path can't be copied to `/persist`, for example on a full disk, `/` isn't wiped at that boot, so the files aren't lost. `ephemeral doctor` reports it, and the next boot tries again, unless a program has written to the empty folder by then: [docs/persistence.md](docs/persistence.md) has how to copy them out.

### Fixed

- A power cut or an error at the wrong moment of the reset could leave no `/` for that boot, and the next boot then deleted the previous boot's `/`, which should have been kept. The new `/` now takes the old one's place in one step, and a machine an older release left without one gets the last one back.
- A copy of a newly kept path to `/persist` that was cut off part-way counted as finished, and the rest was lost without a word. It now starts again at the next boot.
- On a nearly full disk, the previous boot's `/` could stay for good, because the reset stopped before deleting it. It's now deleted first, and its space is free by the next boot.
- A read-only btrfs subvolume with another one inside it, anywhere in `/`, stopped every reset from then on, and the daily cleanup of the previous `/`.

## 6.11.0

### Changed

- `ephemeral update` waits for the next boot when the config keeps a path that has files in it already. Switching live put an empty folder over them until the reboot, and if a program wrote to it before then, the old files weren't copied to `/persist`.
- When moving to a new release fails, `ephemeral update` puts `flake.nix` and `flake.lock` back, so the machine stays on the release it runs. Before, it was left pinned to the new one, and `ephemeral doctor` said it was on the newest release. A switch that fails halfway goes back too, as the next boot starts the old release.
- `ephemeral doctor` says when the last scheduled backup finished and warns when that's three days ago or more, or never. It also warns when the running system's packages are over a month old, whatever the newest release is.
- `ephemeral shares`, `ephemeral dns` and `ephemeral pass settings` offer to make the config folder yours first, as `ephemeral setup` does. They used to stop half way when it still belonged to root.
- After restoring a kept system folder, such as `/persist/var/lib/bluetooth`, `ephemeral snapshot restore` says it takes a reboot.
- `usePassSettings` gives a warning: it goes away in the next major version. Copy what's in `settings.from-pass.json` into `settings.json`. The Proton Pass SSH agent doesn't use it and stays as it is.
- Releases may be deleted once they're 90 days old. A machine that pins one still builds.
- `ephemeral setup` also asks for the desktop, the time zone, language and keyboard, Tailscale and fingerprint login, on the small install too. Enter at a question keeps what's there, and only what you change is written to `settings.json`. Before, it filled in the defaults of the options it asked about.
- In a terminal, `ephemeral update --previous` and `--as-installed` ask first. A script that calls them goes on as before.
- `ephemeral update` takes `--now` anywhere, and refuses words it doesn't know and options that don't go together before it does anything. Options for `nh` go after `--`.
- `ephemeral backup save` saves all of `/persist/etc/nixos`, your own modules and `settings.from-pass.json` included, apart from the git history.
- `ephemeral backup setup add` refuses a folder that's in memory, on the disk it's a backup of, or not there because its disk isn't plugged in.
- Podman no longer removes unused images and stopped containers every week. It also deleted stopped containers made with `sudo podman`. To clean up yourself: `podman system prune`. `virtualisation.podman.autoPrune.enable = true` in a module of yours turns the weekly one back on.
- Messages name the commands as `ephemeral --help` lists them. The older names still work.
- `ephemeral report` leaves out drive serial numbers, MAC addresses and Control D ids from the logs. It says which desktop runs and which one the next rebuild has.
- `settings.example.json` is gone; [docs/settings.md](docs/settings.md) lists every setting with its default. A `settings.json` only needs `username`.
- A wrong value in `settings.json` stops the rebuild even when nothing uses that setting yet. It used to be found only once another setting turned it on.
- Unticking a Flatpak in `ephemeral apps` removes it only if ticking it installed it. One that was there before is left alone, and so is one ticked in 6.10.5 or earlier, when that wasn't recorded: remove it with `flatpak uninstall --user <id>`.
- A machine without a desktop no longer gets the desktop theme: no cursor, fonts or GTK and Qt settings.
- OpenVPN is an app in `ephemeral apps` like the other VPNs, ticked by default. Untick it to leave it out.
- When a dotfile takes the place of a file a program wrote, only the newest `.hm-backup` is kept. A second one used to stop every dotfile from being set up.
- The check for a new release runs once a day even if the machine was off at that time.
- `ephemeral doctor lost` and the audit say which files are made again at every boot. `lost --json` has them in `rebuilt`.
- `/etc/ephemeral/kept` is gone; `ephemeral doctor kept` prints the same list, from `/etc/ephemeral/kept.json`.
- A setting that a module of yours changes, and a `-name` in `apps.json` that isn't an app, give a warning at the rebuild.

### Added

- `ephemeral dns --from-pass` takes the Control D resolver id from Proton Pass.
- The docs are on the machine, in `/etc/ephemeral/docs`, so a message that names a page helps without a network too.
- `ephemeral help COMMAND` shows that command's options, and `--help` works on `ephemeral backup`, `pass` and `persistence` and their commands.
- `ephemeral doctor` says when `settings.json`, `apps.json`, `smb-shares.json` or `backup.json` isn't valid JSON.
- What to do about a forgotten disk passphrase, and how to add a recovery key, in [docs/security.md](docs/security.md#a-forgotten-disk-passphrase).
- `stylix.enable = lib.mkForce false` turns the theme off on every desktop.
- `system.stateVersion` and `home.stateVersion` can be set in a module without `mkForce`, for a new machine. Leave them alone on one that's installed.
- `ephemeral apps list --json` has `flatpak_installed`, whether a Flatpak is really there.

### Fixed

- `ephemeral setup` shows your current choices again. Pressing enter through it could turn off encrypted DNS and the extra shell tools, and turn OpenSnitch back on. If you've run it before, check `encryptedDns`, `extras` and `useOpenSnitch` in `settings.json`.
- `ephemeral setup` offers the battery charge limit on laptops that have one. The question never came up.
- A failing disk now shows a notification. smartd noticed it, but only wrote it to the journal.
- A scheduled backup skipped on battery no longer counts as the last finished one in `ephemeral persistence` and the Ephemeral panel.
- OpenSnitch lets the daily check for a new release through: that one request to `api.github.com`, and nothing else `curl` does there. It gave up before anyone could answer the prompt.
- The Latin American keyboard layout (`latam`) and variants with capitals, such as German `T3`, are accepted.
- [Backups](docs/backup.md) is right about what isn't in a backup, how to add it, and how to get everything back after a reinstall, also with only the Borg repository. [When something breaks](docs/troubleshooting.md) covers a full disk.
- `ephemeral shares` no longer loses shares that are only in `smb-shares.json`. It kept a second list in `/persist/etc/smb/shares.list` and wrote the file from that. The file is the only list now: what's still only in the old one is added to it the first time you run the command, and the old list is renamed to `shares.list.old`. A share that's replaced keeps its password when the list can't be saved.
- Moving to a new release locks it in a copy first, so `flake.nix` and `flake.lock` always belong together. If the move is cut off, by a power cut or a kill, the next `ephemeral update` goes back to the release that runs. What you edit meanwhile is kept.
- `ephemeral pass settings` changes nothing unless every field could be read and has a value a rebuild takes. When Proton Pass couldn't be read it wrote an empty `settings.from-pass.json`, and a single field that couldn't be read was dropped.
- `ephemeral setup` and `ephemeral apps` go by the settings a rebuild uses: with the desktop left out of `settings.json`, or set through Proton Pass, `ephemeral apps` offered the wrong apps.
- `ephemeral snapshot restore` puts things back as they were when the copy fails, is stopped, or can't be put in place, and refuses a folder something is mounted on.
- Two commands that save at the same moment, such as two apps ticked quickly in the panel, no longer undo each other. The app picker keeps what was added elsewhere while it was open.
- `ephemeral backup setup` stops on a `backup.json` that's empty, cut off or not one list, instead of replacing it. `remove` no longer removes two repositories of the same name at once, and `--from-pass` says when nothing came from Proton Pass.
- An app's data copied over from its Flatpak is copied again when the first copy was cut off.
- A scheduled backup whose connection dies ends after a few minutes instead of holding off sleep.
- `ephemeral update --previous` leaves the current system as the next boot's when the boot menu can't be changed. `ephemeral update` says when it couldn't reach GitHub to look for a newer release.
- An empty host key for unlocking a server over SSH, left by a full disk or a power cut, is made again.
- `ephemeral doctor --fix-root-reset` goes on from where it was stopped, and `ephemeral doctor previous copy` leaves nothing half copied.
- `ephemeral doctor` and `ephemeral persistence` use words and plain symbols on the text console, whose font has no ✓ or ✗.
- `ephemeral pass ssh-keys` says when it can't write a key.
- The small install warns that SMB shares aren't mounted there, as it does for the other settings it ignores, and its welcome message names `ephemeral setup`.
- Installing or removing a Flatpak that failed is tried again at the next login, and `ephemeral doctor` shows it. A removal that failed was forgotten.
- With Secure Boot on, a boot loader that doesn't hold the menu's checksum is refused before it's signed.
- With Control D, OpenSnitch lets the system's encrypted DNS through without asking, as it already did with `encryptedDns`.
- The sandboxed firmware update helper is no longer replaced by the package's own.
- The menu says when a report is still running, and doesn't start it twice.
- Going to a path below a file in the persistence explorer stops at the file.
- An error about a value in `smb-shares.json` or `backup.json` names the file.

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

