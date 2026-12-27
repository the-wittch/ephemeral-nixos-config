# Security notes

Found a security problem? Report it privately, as described in [SECURITY.md](../SECURITY.md).

- The disk is LUKS2 with argon2id. `/boot` is not encrypted, so someone with the laptop in hand could swap the kernel or initrd for one that records the passphrase, unless [Secure Boot](#secure-boot) is on. TRIM passes through the encryption, which shows which blocks are in use but not what's in them.
- `/` starts empty on every boot, so anything that isn't explicitly kept on `/persist` disappears. That undoes a mistake, but it won't get rid of malware. Anything running as you can hide in your home folder, in shell startup files or autostart entries, and the home folder is kept. With root it can also change `/persist`, the empty snapshot `/` is reset from, and the boot partition. And nothing is wiped until the next reboot anyway. Even then the previous boot's `/` stays on the disk until the boot after, or for about a day, so its files [can still be copied out](persistence.md#after-a-reboot). It isn't booted from, and it's inside the disk encryption like everything else; `ephemeral.keepPreviousRoot = false` deletes it at every boot instead. Deleting isn't erasing: the freed blocks keep what they had until they're trimmed or written again.
- Users are defined by the config, so `passwd` doesn't stick. Change your password with `ephemeral password`. It asks twice and only replaces `/persist/passwords/$USER` once it has a valid hash, since an empty or broken file there locks you out at the next boot.
- Everything in `/persist/etc/nixos` is copied into the Nix store at every rebuild, where any user and service can read it. `.gitignore` makes no difference, and the `.git` folder is copied too, so your machine flake's history ends up there. Keep secrets in `/persist/etc/<name>`, owned by root with mode 600, the way the Control D id and SMB passwords are kept. `ephemeral update` and `ephemeral setup` refuse to rebuild when the folder has a file named like a key or password, a private key or token inside a file, or a token in a git remote URL. They can't see a secret that was committed and deleted again: it's still in `.git`, so rewrite the history or start a fresh repo.
- Root has no password. sudo is limited to the `wheel` group, and so is the Nix daemon.
- The firewall is on and SSH is off. `"server": true` turns SSH on and opens port 22, for the keys in `sshKeys` only, and at boot lets those keys unlock the disk on port 2222 ([Servers](servers.md)). In a module of your own, `services.openssh.enable = true` turns SSH on with port 22 still closed, so open it in `networking.firewall.allowedTCPPorts` too. Its host key is kept in `/persist/etc/ssh`. On the full system, OpenSnitch blocks outgoing connections you haven't allowed. At boot, new outgoing connections are refused until its daemon is filtering, and the same happens if the daemon crashes, until it's back a few seconds later. Stopping it with `systemctl stop` lets everything through.
- Wi-Fi uses a different MAC address on each network, and LLMNR is off.
- Kernel hardening: no unprivileged BPF, io_uring for root only, restricted ptrace and kernel pointers, and a few rarely used network protocols blocked. The kernel image is protected too, which rules out kexec and hibernation.
- The IOMMU limits each device to the memory it's given, which makes DMA attacks over Thunderbolt and USB4 much harder once the kernel is running. It doesn't cover the firmware and boot loader before that.
- Unfree packages must be listed by name in `ephemeral.unfreePackages`.
- On the full system, `nix-ld` lets prebuilt Linux programs run unpatched. Turn it off with `programs.nix-ld.enable = lib.mkForce false`.
- Once `/persist/etc/nixos` is yours, which `ephemeral update` and `ephemeral setup` offer, anything running as you can change what the next rebuild installs as root. Leave it owned by root if that matters more than editing it without sudo.
- The root services this repo adds run sandboxed by systemd, with a system call filter: Control D, Flathub, the default user picture, the check that `/` was reset, the snapshot setup, and the list of snapshot dates for the panel. Two aren't: the one that makes the credential key, because it mounts that key into the running system, and the one that deletes the previous boot's `/`, because it mounts the whole btrfs; OpenSnitch's boot guard has all of it but a private network, since its rules go into the system's own; and systemd's own unit that saves the machine id keeps systemd's settings, with only its target changed to `/persist`. A check finds them by where they're defined, so a new one without a sandbox fails CI.
- The firewall, OpenSnitch and the sandbox do different jobs. The firewall refuses connections coming in, OpenSnitch asks about programs connecting out, and the sandbox limits what a service can touch if it's broken into. OpenSnitch's rules are per program, so once `curl`, `ssh` or a browser is allowed, anything running as you can connect out through it.
- On the full system, Syncthing's web page asks for a password, so an app in a sandbox that can still reach localhost, such as a Flatpak with network access, can't change what's shared. An app that can read `~/.config/syncthing` can still use the API key there.
- The Proton Pass session is in your home folder, so anything running as you can reach it; see [Proton Pass](features.md#proton-pass).
- Docker and virt-manager in `ephemeral apps` add you to the `docker` or `libvirtd` group, and either one lets anything running as you become root without your password.
- On niri and Umbriel, Noctalia locks the screen after 10 idle minutes and before the laptop sleeps. Plasma and GNOME use their own lock settings. Super+Alt+L locks the screen on niri, Umbriel and GNOME, where GNOME's own Super+L works too. Plasma locks with Super+L; there, Super+Alt+L switches the keyboard layout.
- smartd's desktop warnings go over the system bus, which lets any local process show you a notification. That's fine with the single user this setup has; turn it off with `services.smartd.notifications.systembus-notify.enable = false`.
- With `fingerprint` on, a finger also works for `sudo`, and for the desktop's admin prompts, `pkexec` and `run0`. To keep them on the password only, set `security.pam.services.sudo.fprintAuth = false` and `security.pam.services.polkit-1.fprintAuth = false` in a module of your own.

## What it connects to

There's no telemetry. Out of the box, the machine talks to:

- time servers, to keep the clock right: Cloudflare, Netnod and PTB over NTS, which proves the answer came from them, and the NixOS pool (`2.nixos.pool.ntp.org`), which only counts when it agrees with them;
- the firmware update service (LVFS), on fwupd's own hourly timer, for the list of updates; nothing is installed without you;
- GitHub, when `ephemeral update` or `ephemeral doctor` looks for a newer release, and once a day on a desktop, to say when one is out (`systemctl --user mask ephemeral-update-notify.timer` stops that), and GitHub and the NixOS binary cache when a rebuild fetches what it needs;
- Flathub, only to install the apps you picked from there, and once a week to update them when `flatpakUpdates` is on;
- on niri and Umbriel, GitHub again, where Noctalia reads its list of plugins.

Each request shows your IP address to that service, as any download would. What you turn on adds its own connections: the DNS provider or Control D, Tailscale, and scheduled backups to your storage box. OpenSnitch's prompts stay on the machine, and `ephemeral report` only prints; it sends nothing.

## What it trusts

Everything installed comes from the release your `flake.nix` pins and the inputs its `flake.lock` fixes, built by NixOS's build farm and signed with its key, or built on your machine. A release tag can't be moved once pushed. That makes a change visible, not impossible: a compromised nixpkgs, Home Manager or other input would reach you through an update like any fix would. So would a release from someone who got into the maintainer's GitHub account or its update token: nothing on the machine checks a signature. `ephemeral update` shows the changelog of each release before moving to it, and `--previous` goes back.

## Secure Boot

Off unless `"secureBoot": true` is in `settings.json`. With it on, the firmware only starts a Limine signed with keys made on this machine, and that Limine only starts the kernels and initrds its signed menu lists, checked by their checksums. It's what stops the swapped kernel or initrd in the first note above.

To turn it on:

1. Restart into the firmware setup and put Secure Boot in Setup Mode. Deleting only the platform key (PK) does that, and keeps the list of revoked bootloaders (dbx). Look for it under Secure Boot; on Dell it's in Expert Key Management. On a Framework, delete the PK under Administer Secure Boot, PK Options, and don't use "Erase all Secure Boot Settings": it stops the firmware reporting Secure Boot at all (see [troubleshooting](troubleshooting.md)). If the firmware only has "Delete all keys" or "Reset to Setup Mode", use that, but the dbx goes with it: after step 3, run `fwupdmgr refresh && fwupdmgr update` to put the current one back; `ephemeral doctor` warns while it's missing. Secure Boot stays off in Setup Mode, so the machine starts as before.
2. Set `"secureBoot": true` and run `ephemeral update`. It makes the keys, signs Limine, and puts the keys into the firmware. Microsoft's keys go back in with them, and the firmware's own where it lists them, so docks, graphics cards, firmware updates and Windows on another disk keep working.
3. Restart into the firmware setup again. Turn Secure Boot on, and set a firmware password: without one, anyone can turn Secure Boot off there.

On a new install of the full system, the installer does step 2: do step 1 before you boot the installer, tick Secure Boot on its options screen, and do step 3 at the first reboot. The small install skips that screen, so turn it on afterwards as above. It says at the end whether the keys went into the firmware.

`ephemeral doctor` says which of these steps the machine is on. If you turn `secureBoot` on in the same rebuild as an update from a release before v4.8.0, the keys aren't put into the firmware yet, because that rebuild still keeps them where the next boot wipes them; it says so, and the next `ephemeral update` finishes the job.

The keys are kept in `/persist/var/lib/sbctl`, encrypted with the rest of the disk, and `ephemeral backup save` saves them. After a reinstall, restore the backup before you turn `secureBoot` on. Otherwise new keys are made that the firmware doesn't trust, and the machine won't start until you put the firmware in Setup Mode again and rebuild.

To turn it off, turn Secure Boot off in the firmware first, then set `"secureBoot": false` and rebuild. The other way round, the next Limine isn't signed and the firmware refuses it. If that happens, turn Secure Boot off in the firmware, and it starts again.

Firmware updates from `fwupdmgr update` or the desktop's software centre keep working with it on. fwupd installs them through a small EFI program of its own, which is signed with this machine's key at every boot, so the firmware starts it. `ephemeral doctor` lists the updates waiting.

Secure Boot doesn't help once something has root on the running system: it can read the keys and sign whatever it likes, and load kernel modules nobody signed. The keys are also in the hourly snapshots of `/persist` for up to four weeks, root-only like the rest of them, so after replacing keys that leaked, the old ones are still there until those expire.

## TPM unlock

With Secure Boot on, the disk can be unlocked with a short PIN instead of the passphrase. `ephemeral setup` asks how to unlock it when the machine has a TPM 2.0 and Secure Boot is on; picking the TPM PIN asks for the passphrase once, then the new PIN twice. The passphrase stays and keeps working.

At boot the TPM only gives up the disk's key when the PIN is right and Secure Boot is in the state it was in when you picked the PIN: on, with this machine's keys and the same revocation list (PCR 7). Secure Boot already makes sure only your Limine starts, and Limine only starts kernels and initrds it has a checksum for, so that state covers the whole boot. After a run of wrong PINs it stops answering for a while, which is what makes a short PIN safe. How many it takes, and how long it waits, are the TPM's own settings: 3 tries on the software TPM in the tests, often many more on a PC's. `sudo nix shell nixpkgs#tpm2-tools -c tpm2_getcap properties-variable` shows them in hexadecimal, as `TPM2_PT_MAX_AUTH_FAIL` and `TPM2_PT_LOCKOUT_INTERVAL`, which is in seconds. The PIN is also run through Argon2id before the TPM sees it, so a TPM that gives up its secrets doesn't give up the disk without the PIN.

The boot always asks for the PIN first, since the TPM needs it to try. A wrong PIN is asked for again. The boot asks for the passphrase once the TPM won't unlock the disk:

- after enough wrong PINs that the TPM stops taking them. A forgotten PIN gets you to the passphrase this way, and until the TPM takes PINs again, every boot asks for the PIN before it asks for the passphrase;
- when Secure Boot is off, or its keys or revocation list changed, which a firmware update can do. Whatever you type for the PIN, it then asks for the passphrase. Run `ephemeral setup` and pick the option that enrolls the PIN again;
- after the TPM was cleared in the firmware settings, or with the disk in another machine, the same way.

It doesn't help against someone who knows the PIN and has the laptop, nor against something with root on the running system. Someone who has the laptop twice could swap in a disk of their own that asks for the PIN the same way, then use it with the real disk; a PIN typed where the laptop was out of your sight is worth changing. The PIN starts any system in the boot menu built with TPM unlock on, older ones included. `ephemeral doctor` says whether TPM unlock is set up, and, run with sudo, whether the disk has its TPM slot. LUKS header backups made before keep opening with the passphrase. To go back to the passphrase only, pick it in `ephemeral setup`, which removes the TPM slot.

## Changing secrets

Each secret has its own way to change it:

- **Login password**: `ephemeral password`.
- **Disk passphrase**: `sudo cryptsetup luksChangeKey /dev/disk/by-partlabel/disk-main-luks` asks for the current one, then the new one. The TPM PIN, if you use one, keeps working. LUKS header backups made before still open with the old passphrase, so make a new one with [`ephemeral backup header`](features.md#luks-header-backup) and destroy the old copies. See also [a forgotten passphrase](#a-forgotten-disk-passphrase).
- **TPM PIN**: `ephemeral setup`, and pick the option that enrolls the PIN again. It asks for the passphrase, then the new PIN twice.
- **The machine's SSH host key**, with SSH turned on: `sudo rm /persist/etc/ssh/ssh_host_*` and `sudo systemctl restart sshd`, which makes new ones. Computers that connect to this one then warn that the key changed, until you remove the old one from their `known_hosts`.
- **Your own SSH keys**: in your password manager, if you use its [SSH agent](features.md#ssh-agent); otherwise the files in `~/.ssh`. Replace the public half wherever it's authorized, `sshKeys` on a server included.
- **The Control D id and SMB passwords**: `ephemeral dns`, or `ephemeral setup`, and `ephemeral shares`.
- **Syncthing's web page password**: `rm /persist/etc/syncthing/gui-password`, then `sudo systemctl restart syncthing-gui-password syncthing-init` makes a new one.
- **The scheduled backups' passphrase**: `sudo borgmatic key change-passphrase` changes it in each repository, then write the new one to `/persist/etc/borg/passphrase` with `sudo tee`. Their SSH key: remove `/persist/etc/borg/ssh_key*`, run `ephemeral backup setup` for a new one, and replace the old one where it's authorized.
- **Secure Boot keys**: only worth replacing if they leaked. That means Setup Mode again and new keys, as in [Secure Boot](#secure-boot), and the old ones stay in the snapshots until those expire.

Run `ephemeral backup save` afterwards, so the copy of these off the machine is the current one.

## A forgotten disk passphrase

With a TPM PIN you hardly ever type the passphrase, and a firmware update can be what makes the boot ask for it. Try it now and then:

```bash
sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/disk-main-luks && echo "It's right."
```

As a second way in, add a recovery key, which systemd makes and shows once. It asks for the passphrase first. Write it down and keep it away from the machine, and make a new [LUKS header backup](features.md#luks-header-backup) afterwards, since an older one doesn't have it:

```bash
sudo systemd-cryptenroll --recovery-key /dev/disk/by-partlabel/disk-main-luks
```

The boot takes it in place of the passphrase, and changing the PIN leaves it alone.

If you've forgotten the passphrase and have no recovery key, nothing can set a new one. While the machine still runs, or the PIN still opens it, [back up](backup.md) your home folder and run `ephemeral backup save`, then reinstall. Don't change Secure Boot or update the firmware before that.
