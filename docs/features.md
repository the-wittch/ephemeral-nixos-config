# Features

## Snapshots

On the full system, snapper keeps read-only snapshots of `/persist`, and with it your home folder: 24 hourly, 7 daily and 4 weekly. They undo deletes and bad edits, but they're on the same disk, so they aren't a [backup](backup.md).

To bring back a file or folder as it was:

```bash
ephemeral snapshot restore ~/path/to/file
```

It lists the snapshots that have it, with their dates, and puts back the one you pick. What's there now is moved aside first, to `<name>.before-restore-<time>`, so the restore can be undone. It works for your home folder and anything on `/persist`; for another kept path, give where it's kept, such as `/persist/var/lib/bluetooth`, and reboot afterwards, since the system keeps using the old one until then. `sudo snapper -c persist list` shows every snapshot.

On the full system with niri or Umbriel, right-click a file or folder in the file manager and choose **Scripts → Restore from a snapshot**, or right-click a folder's empty space to restore that folder; the restore opens in a terminal. The System page of the [Ephemeral app](appearance.md#the-ephemeral-app) on GNOME and Plasma, or of the [Ephemeral panel](appearance.md#niri-and-umbriel) on the other two, has a box for the path, shows when the last snapshot was taken, and warns when they've stopped.

Only root can read them, because old snapshots still contain old password hashes and keys. Exclude `/persist/.snapshots` from Borg or any other backup of `/persist`, or every snapshot is backed up again. The small install has no snapshots.

## LUKS header backup

If the LUKS header at the start of the disk gets damaged, the disk can't be unlocked even with the right passphrase. Keep a copy on a USB stick, with its name in place of `STICK`:

```bash
ephemeral backup header /run/media/$USER/STICK/luks-header.img
```

It refuses to write onto the encrypted disk itself or into memory. The copy unlocks with every passphrase the disk had when it was made, so after changing or removing one, make a new copy and destroy the old ones.

## Disk health

smartd watches the disks and sends a desktop notification when one starts to fail.

## Encrypted DNS

By default, DNS goes unencrypted to whatever server the network hands out, so the network can see and change every name you look up. `ephemeral setup` or the installer can send it over TLS to a public resolver instead, with no account:

| `encryptedDns` | provider |
|---|---|
| `cloudflare` | Cloudflare, no filtering |
| `quad9` | Quad9, blocks known malware domains |
| `adguard` | AdGuard, blocks ads and trackers |

For any other server that speaks DNS over TLS, such as Mullvad, NextDNS or one at home, pick "Other" and give the servers as `address#name`. The name is the one on the server's TLS certificate, and it's required, since without it anyone on the network could pretend to be the server. In `settings.json`:

```json
"encryptedDns": "custom",
"customDns": [ "194.242.2.2#dns.mullvad.net", "2a07:e340::2#dns.mullvad.net" ]
```

DNS over HTTPS isn't supported; systemd-resolved, which does the lookups, only speaks DNS over TLS. For a server without any encryption, like a Pi-hole on your own network, leave `encryptedDns` at `none` and set it in a module of your own:

```nix
{
  flake.modules.nixos.pc.networking.nameservers = [ "192.168.1.2" ];
}
```

It's strict: when the provider can't be reached over TLS, names don't resolve, rather than falling back to plain DNS. That also means a hotel or airport Wi-Fi login page that relies on hijacking DNS won't open; see [When something breaks](troubleshooting.md). On the full system, OpenSnitch lets the resolver through on port 853 without asking. This works on the small install too.

## Control D

For your own filtering rules, Control D gives you a resolver id. It's only on the full system.

Pick Control D under DNS in `ephemeral setup`, and give the id there. To change only that, or to turn it off:

```bash
ephemeral dns
ephemeral update
```

Either one stores your resolver id in `/persist/etc/controld-resolver` (root only, never in the Nix store) and sets `"encryptedDns": "controld"` in `settings.json`. All DNS then goes over TLS to Control D, with no fallback servers. The id is part of the server name, `<id>-<hostname>.dns.controld.com`, which TLS sends unencrypted, so your network can see both. The hostname is how Control D tells your devices apart in its dashboard and logs; renaming the machine shows up there as a new device. It tells Control D which settings to use; it doesn't log you in.

With the id in Proton Pass, `ephemeral dns --from-pass` takes it from there and turns Control D on without asking anything. It reads `pass://Personal/nixos-settings/controldResolver`; give it another `pass://VAULT/ITEM/FIELD` if yours is somewhere else.

## SMB shares

```bash
ephemeral shares
ephemeral update
```

Asks for a label, the server, share, mount point, user and password, all on one form, and shows what it adds or replaces before it saves. It removes a share too. The password goes to `/persist/etc/smb/<label>.creds` (root only) and the mount to the gitignored `smb-shares.json`, which is the only list of them. Shares are only mounted on the full system. Mounts use SMB 3.1.1 with encryption (`seal`), and don't block booting if the server is away.

## NVIDIA

The installer asks about drivers when it finds an NVIDIA card, and writes the answer to `nvidia` in `settings.json`. To change it later, edit that key and rebuild. `open` uses the current driver with NVIDIA's open kernel modules; `legacy` uses the 580 driver, the last one for GTX 900 and 10 series cards. The driver isn't in the NixOS binary cache, since it's unfree, so the first build compiles its kernel module and takes a few minutes.

Laptops with both an NVIDIA and an Intel or AMD GPU also need [PRIME](https://wiki.nixos.org/wiki/NVIDIA) set up in a module of your own, with the bus IDs from `lspci`.

## GNOME extensions

GNOME's own Extensions app is hidden; Extension Manager, ticked by default in `ephemeral apps`, takes its place. The tray (AppIndicator) and Caffeine extensions come from Nix and are on by default. A copy of an extension in `~/.local/share/gnome-shell/extensions` takes precedence over the Nix one, so remove it there to use the version from this repo.

## Accessibility

The Orca screen reader is installed on every desktop. GNOME turns it on in Settings, Accessibility, which also has high contrast and larger text, and Plasma in System Settings, Accessibility. On niri, Super+Alt+S starts and stops it; on Umbriel, start `orca` from the launcher. To make text larger in GTK apps on niri and Umbriel:

```bash
gsettings set org.gnome.desktop.interface text-scaling-factor 1.25
```

## Laptops and fingerprint login

The installer sets `laptop` when it finds a battery, and asks about `fingerprint` when it sees a USB device from a fingerprint reader maker. Enroll a finger once with `fprintd-enroll`; after that the login screen and sudo accept it. Enrolled prints are kept on `/persist`.

Power profiles (power saver, balanced and performance) are in each desktop's power menu, and in Noctalia's control centre on niri and Umbriel. On NVIDIA laptops the card's memory is kept across suspend.

A battery lasts longer if it isn't kept at 100%. Where the firmware lets the kernel set it, `ephemeral setup` offers to stop charging at 80%, or 60% for a laptop that's nearly always plugged in; it's `"batteryChargeLimit"` in `settings.json`, any value from 50 to 100. `ephemeral doctor` says whether the battery took it: some firmware only accepts certain values, and some has its own setting instead, under Power or Battery in the firmware setup.

## WireGuard

NetworkManager handles WireGuard itself, so there's nothing extra to install. On GNOME or Plasma, import a `.conf` file from the network settings (VPN, then import from file); `nmcli connection import type wireguard file wg0.conf` does the same from a terminal.

## Other VPNs and proxies

OpenVPN, OpenConnect (Cisco AnyConnect, GlobalProtect, Fortinet, Pulse) and strongSwan (IPsec, IKEv2) are in `ephemeral apps` under Utilities, with OpenVPN ticked by default. Their connections are then set up in the desktop's network settings, like WireGuard's; OpenVPN imports `.ovpn` files there. On the full system, OpenSnitch asks about the VPN program the first time it connects.

Two things to know about any of them:

- **DNS stays encrypted, and goes to your DNS provider, not the VPN's.** With encrypted DNS or Control D on, every name is looked up over TLS, and a VPN's own DNS server rarely speaks TLS. So a work VPN's internal names, such as `intranet.corp.example`, don't resolve. To let one VPN connection use its own DNS server in plain DNS, for the names it hands out: `nmcli connection modify <vpn> connection.dns-over-tls no`, then connect again.
- **There's no kill switch.** When a VPN connection drops or is turned off, traffic goes out directly. Encrypted DNS still applies, but what you connect to is visible to the network again. A provider's own app may have a kill switch; NetworkManager doesn't.

GNOME and Plasma set a proxy in their network settings, for the apps that follow them. For every program, set it in a module of your own:

```nix
{
  flake.modules.nixos.pc.networking.proxy = {
    default = "http://proxy.example.com:3128";
    noProxy = "127.0.0.1,localhost,.example.com";
  };
}
```

## Syncthing

The full system runs Syncthing as you, with its web page at http://127.0.0.1:8384 and new folders in `~/Syncthing`. The page asks you to log in with your username and the password in `/persist/etc/syncthing/gui-password`, which is made the first time Syncthing starts; let the browser remember it. Syncthing Tray's setup reads the API key from Syncthing's own config, so the tray works without it. The firewall keeps Syncthing's listening port, 22000, closed.

## Tailscale

Set `"useTailscale": true`, rebuild, then sign in once with `sudo tailscale up`. Its state stays on `/persist`, and OpenSnitch gets a rule that lets `tailscaled` through.

## Reaching the machine from your other devices

SSH is off, and the firewall closes every port. To reach this machine when you're away from it, or to fix it when its desktop won't start, turn SSH on for Tailscale only, with keys and no passwords. Turn on `useTailscale` first, then add a module with your public key:

```nix
{
  flake.modules.nixos.pc =
    { config, ... }:
    {
      services.openssh = {
        enable = true;
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
        };
      };
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];
      users.users.${config.ephemeral.settings.username}.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleKeyReplaceWithYours you@phone"
      ];
    };
}
```

Then, from another device on your tailnet, `ssh <user>@<this machine>` gets a shell, where `ephemeral update --previous` or `ephemeral doctor` work as at the keyboard. Its host key is kept in `/persist/etc/ssh`. Anyone with the key and a place on your tailnet can log in, so keep the key in Proton Pass or a hardware key, and remove a lost device from the tailnet. There's no remote desktop. An SSH shell is enough to fix a machine, and it's one less service listening. For a machine that should always be reachable, see [Servers](servers.md).

## Scanners

On the full system, SANE and Document Scanner are installed on every desktop. SANE's own drivers cover most USB scanners. Network scanners go through the driverless `sane-airscan` backend, but they aren't found automatically, because mDNS discovery (Avahi) is off on purpose. Add yours by address in a module of your own:

```nix
{
  flake.modules.nixos.pc.environment.etc."sane.d/airscan.d/local.conf".text = ''
    [devices]
    "Office scanner" = http://192.168.1.50/eSCL
  '';
}
```

## Running things without installing them

On the full system, type a command that isn't installed and the shell names the package that has it. `, cowsay hello` runs it once without installing anything. Both use a prebuilt package index from [nix-index-database](https://github.com/nix-community/nix-index-database).

## Shell

With `extras` on, each new Ghostty window opens with fastfetch: the wallpaper's snowflake breaking up into pixels, in coloured characters with EPHEMERAL under it, next to the system info in boxed sections (System, Hardware, Desktop, Terminal). Ghostty opens at 151×43 so both fit. The logo is drawn from `assets/wallpaper.svg` when the system is built (`modules/dotfiles/fastfetch/`), so it follows the wallpaper if you change that file. fzf adds Ctrl-T (pick a file) and Alt-C (jump to a directory). atuin owns Ctrl-R: a searchable history that stays on this machine, with no account or sync. Import your existing history once with `atuin import auto`. `bat` is `cat` with syntax highlighting, and `tldr <command>` shows short examples.

## Apps

On the full system, `ephemeral apps` is where apps come from. What isn't in it is part of the desktop or the system: the terminal, the file manager, the image and PDF viewers, the text editor and the services.

It offers over 100 common apps by category: browsers, chat, office, password managers, media, graphics, games, development, terminal apps, utilities, security testing (Metasploit, Nmap, Burp Suite, Ghidra and more), Nerd Fonts, system tuning and virtual machines. "Search all apps" at the top of its menu, or `/`, finds one by the start of any word in its name or description, and ticks or unticks it there. Labels show which ones are unfree, which come from Flathub, and which carry a warning (Docker and Wireshark add you to a powerful group, LocalSend opens a port, Nmap notes that OpenSnitch asks about each host a scan reaches). How many are waiting to be added and removed is always shown, and a review lists them, with every warning again, before anything is saved.

The installer offers the same list. Your picks are saved to `apps.json` next to `settings.json`, a plain list such as `["discord", "obsidian", "-vlc"]`, where `-vlc` leaves out an app that's ticked by default. Commit it with the rest of your machine flake; it isn't a secret, and it brings the same apps to your next machine. On a rebuild:

- Nix packages are installed system-wide, and unfree ones are added to the allowlist for you.
- Apps that need more (Docker, Wireshark, GameMode, LocalSend) get their settings, groups and `/persist` folders.
- Flathub apps are installed for your user at login, from the same pinned Flathub file as the system remote. Unpicking one removes it, but only if it was installed this way: a Flatpak that was there before you picked it stays, and so does one picked in 6.10.5 or earlier, when that wasn't recorded. `flatpak uninstall --user <id>` removes those. An install or removal that fails is tried again at the next login. Flatseal is the only Flatpak in the list; the rest are Nix packages.
- An app that was a Flatpak in the list before 6.2.0 (Thunderbird, Pika Backup, Remmina, Lutris, Heroic, Prism Launcher, NewsFlash, Inkscape and Krita) has its settings and data copied from `~/.var/app` to where the native app looks, once, at the first login after the move. Nothing that's already there is overwritten, and the Flatpak's copy stays in `~/.var/app` until you delete it. Passwords a Flatpak kept in its own keyring don't come across, so the app asks for them once.

Some apps are ticked from the start: Firefox, VLC, 7-Zip, Syncthing Tray, htop, ripgrep, dig and the WireGuard tools, plus GNOME Tweaks and Extension Manager on GNOME, or Discover and Partition Manager on Plasma. They're installed unless you untick them. Apps for one desktop are only offered, and only installed, on that desktop. A machine with no desktop is offered only the terminal apps, and of the ones ticked from the start it gets htop, ripgrep, dig and the WireGuard tools.

A name in `apps.json` that's no longer in the catalog gives a warning, not a failed build.

The same can be done without the menus, by the app's name as `ephemeral apps list` shows it:

```bash
ephemeral apps list            # what's installed, and what's waiting for a rebuild to be added or removed
ephemeral apps add obsidian    # an app with a warning shows it and asks; a script needs --yes
ephemeral apps remove vlc
ephemeral apps apply           # rebuild, so the changes are installed
```

The Apps page of the [Ephemeral app](appearance.md#the-ephemeral-app) on GNOME and Plasma, and of the [Ephemeral panel](appearance.md#niri-and-umbriel) on niri and Umbriel, does the same with buttons. Add and Remove only change your picks in `apps.json`, and an app with a warning shows it and asks first. What the next rebuild will do with them is listed above the apps, each can be undone, and Apply opens the rebuild in a terminal. In Noctalia's launcher, `/app` and part of a name finds an app, and Enter adds or removes it.

`ephemeral apps list --json` prints the list for scripts: each app's `id`, `label`, `category`, `description`, `unfree`, `flatpak`, `warn`, `default`, `picked` (in `apps.json`), `installed` (in the system that's running now), `flatpak_installed` (whether the Flatpak itself is there: true, false, or null when that isn't known or the app isn't one), and `state`, what those come to: `installed`, `available`, `add` or `remove` at the next rebuild, `download` for a Flatpak that's in the system but didn't download, which a rebuild tries again, or `unknown`. Next to `apps` it has `desktop`, the one the list is for, `running_desktop`, the one running now, and `needs_sudo`, whether changing the picks takes your password.

The small install ignores `apps.json` and has a fixed set instead: Firefox, VLC, 7-Zip, vim, distrobox, htop, ripgrep, dig and the WireGuard tools, with GNOME Tweaks on GNOME or Discover and Partition Manager on Plasma. Without a desktop, Firefox and VLC are left out.

Your machine flake can add its own apps to the picker. `label` and `description` can't contain commas:

```nix
{
  ephemeral.apps.anki = {
    label = "Anki";
    category = "Office";
    description = "flashcards";
    package = "anki";
  };
}
```

CI evaluates a machine with every app picked, so a package renamed upstream shows up there before it breaks a rebuild.

## System tuning

zram swap and systemd-oomd are always on, with the swap and reclaim settings CachyOS and Pop!_OS use with zram, and TCP uses BBR, which keeps Wi-Fi and other lossy links faster. Rebuilds run at idle priority, so an update compiling something doesn't slow the desktop, and a service that won't stop holds up a shutdown for 20 seconds at most, not 90. Four more are in `ephemeral apps` under System, off unless you pick them:

- **Profile-sync-daemon** keeps Firefox and Chromium-based browser profiles in RAM and copies them back every 10 minutes and at logout. It helps on slow disks; on an SSD you won't notice much.
- **ananicy-cpp** raises or lowers the CPU and IO priority of known programs, using CachyOS's rules: games and audio up, compilers and indexers down.
- **LAVD scheduler** runs `scx_lavd`, the sched-ext CPU scheduler CachyOS recommends for laptops and gaming. It favours whatever you're interacting with and takes battery life into account, using the stock kernel. `scxctl get` shows which one is running, `scxctl switch -s bpfland` tries another, and `scxctl stop` goes back to the kernel's own until the next boot.
- **bpftune** watches the network and memory and adjusts kernel settings such as TCP buffer sizes as the load changes. None of what it changes overlaps with the hardening settings.

## GPU compute

With `"nvidia"` set, the NVIDIA driver brings its CUDA and OpenCL libraries, so apps that ship their own CUDA, such as Blender and most AI tools, use the card. To give Podman containers the card too, set `hardware.nvidia-container-toolkit.enable = true` in a module of your own and start them with `--device nvidia.com/gpu=all`. On AMD graphics, ROCm OpenCL in `ephemeral apps` under System adds OpenCL, and `clinfo` lists what it finds. nvtop, under Terminal, shows how busy the GPU is on either. The CUDA toolkit itself, for building CUDA code, is several gigabytes; use it from a project's own Nix shell rather than installing it.

## Virtual machines

`ephemeral apps` has a Virtualization category:

- **virt-manager** runs VMs through libvirt. For Windows 11, pick it as the OS and virt-manager adds the TPM 2.0 it needs. For Secure Boot, tick "Customize configuration before install" and check that Firmware under Overview is the `secure` UEFI image. The Secure Boot keys aren't enrolled, which Windows 11 accepts. VM disks and settings are kept in `/var/lib/libvirt`.
- **VM Curator** is a terminal UI that runs QEMU directly, with ready-made profiles for over 130 systems. Its VMs live in a folder in your home, and it finds the UEFI firmware and TPM on its own.
- **GPU passthrough** gives a virt-manager VM the only graphics card on a desktop. In the VM's settings, add the card and its HDMI audio as PCI host devices. Starting the VM logs you out, unloads the GPU driver and hands the card to the guest, so its monitor shows the guest. When the guest shuts down, the card comes back and the login screen returns. If the driver won't let go, the start fails and you're back at the login screen; `journalctl -u libvirtd` says what held it. NVIDIA cards often need their vBIOS as a ROM file on the host device. A VM that gets a second GPU instead isn't affected.

For something that's gone again when you stop it:

- `distrobox ephemeral` opens a shell in a new Linux container, of any distribution, and deletes it when you leave. Distrobox is in `ephemeral apps` under Development.
- `podman run --rm -it <image>` does the same with any container image.
- `qemu-system-x86_64 -snapshot`, with your usual options, runs a VM from its disk image but keeps every change in temporary files, so the image is untouched when it stops.
- `nix run path:/persist/etc/nixos#vm` boots your own config in a throwaway VM; see [Try it in a VM](vm.md).

## Flatpak

Flathub is added system-wide from a pinned copy of its repo file, so its signing key can't be swapped. Install Flathub apps through `ephemeral apps`, or with `flatpak install --user flathub <id>` for anything that isn't in the list.

On the full system with a desktop, your Flatpak apps and the runtimes they use are updated once a week, at a random time in the week and only on mains power, and runtimes nothing uses any more are removed. An app that's open keeps its old version until you restart it. `ephemeral doctor` says when the last update failed. OpenSnitch lets `flatpak` reach Flathub without asking; an app that downloads its files from its maker's own site while installing, as a few unfree ones do, still gets asked about. To update by hand: `flatpak update --user`. To turn the weekly update off, set `"flatpakUpdates": false`.

## direnv

direnv and nix-direnv are on, with the hook in the system zshrc:

```bash
echo 'use flake' > .envrc
direnv allow
```

## Proton Pass

The [SSH agent](#ssh-agent), the [Control D id](#control-d) and the [backup passphrase](backup.md) can each come from Proton Pass.

`ephemeral pass ssh-keys` writes the public half of each SSH key item in `passSshVault` to `~/.ssh/<title>.pub` (lowercased, with anything but letters, digits, `.`, `_` and `-` turned into `_`), for `IdentityFile` lines. It only opens SSH key items. `--list` shows what it would write. `PASS_SSH_VAULT` (or `--vault`) changes where it looks.

`pass-cli` keeps its session in `~/.local/share/proton-pass-cli`, and `PROTON_PASS_LINUX_KEYRING=dbus` tells it to keep its key in the desktop's keyring. Programs running as you can usually reach both, and a Flatpak with access to your home folder can read the folder; Flatseal shows which ones have that. `pass-cli session create-lock` makes it ask for a code before the session is used again. The folder is in the hourly snapshots with the rest of your home, so a copy of the session stays there, root-only, for up to four weeks after `pass-cli logout`.

## SSH agent

An SSH agent holds your private keys and signs with them for `ssh`, `git` and any app that asks. `sshAgent` in `settings.json`, or `ephemeral setup`, picks which one:

| `sshAgent` | the keys come from |
|------------|--------------------|
| `desktop` | the key files in `~/.ssh`, through the desktop's own agent |
| `proton-pass` | the vault in `passSshVault`, through `pass-cli` |
| `bitwarden` | your Bitwarden vault, while the app is open |
| `1password` | your 1Password vaults, while the app is open |
| `custom` | an agent you run yourself, at the socket in `sshAgentSocket` |

Only one is on at a time, and every app uses it, Flatpaks with SSH access included. A change takes effect for apps at the next login. `ssh-add -l` lists the keys the agent has; `echo $SSH_AUTH_SOCK` shows which one it is. While the agent isn't running, `ssh` only has the key files in `~/.ssh`. All but `desktop` need the full system, and the Proton Pass, Bitwarden and 1Password ones a desktop.

### The desktop's own

GNOME, niri and Umbriel have GNOME's (gcr), which finds the keys in `~/.ssh` that have their `.pub` file next to them, and asks for a passphrase when one is first used. Plasma has OpenSSH's, which starts empty: add a key with `ssh-add`, or put `AddKeysToAgent yes` in `~/.ssh/config` and each key is added the first time you use it. It isn't started when GnuPG's agent does SSH (`programs.gnupg.agent.enableSSHSupport`). On the small install Plasma has none.

### Proton Pass's

A user service starts `pass-cli ssh-agent` when you log in and serves the SSH keys in `passSshVault`, so the private keys never have to sit in `~/.ssh`. New keys added to the vault show up within 30 seconds. OpenSnitch gets a rule that lets `pass-cli` reach `proton.me`.

While you're logged out of `pass-cli` the service skips itself and there's no agent. After `pass-cli login`, start it without logging out:

```bash
systemctl --user start proton-pass-ssh-agent
ssh-add -l
```

`journalctl --user -u proton-pass-ssh-agent` shows why the agent didn't start.

### Bitwarden and 1Password

Picking one installs its app. The agent is part of the app, and off until you turn it on there: in Bitwarden, **Enable SSH agent** in the settings; in 1Password, **Use the SSH Agent** under **Developer**. It only answers while the app is running, so let the app start at login in its own settings. 1Password is unfree.

### Your own

KeePassXC isn't an agent: it adds its keys to the one that's running, so keep `desktop` with it. For any other agent, such as `yubikey-agent` or `gpg-agent`, start it yourself and give its socket:

```json
"sshAgent": "custom",
"sshAgentSocket": "~/.ssh/agent.sock"
```
