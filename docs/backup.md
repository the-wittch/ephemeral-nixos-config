# Backups

Snapshots undo a delete, but they live on the same disk. A reinstall, a dead disk or a lost laptop takes them with everything else, so keep a copy somewhere else.

## What to back up

- **Your home folder.** All your files, and the settings of every app.
- **The machine config.** `/persist/etc/nixos` is best kept in a private git repo. What git leaves out is saved by `ephemeral backup save`, below.
- **Secrets you can't download again:** the Control D id, SMB and Wi-Fi passwords, the SSH host key, the Secure Boot keys, and the passphrase of your scheduled backups. They're root-only, so a backup app running as you can't read them; `ephemeral backup save` saves them too.
- **The LUKS header**, once, with [`ephemeral backup header`](features.md#luks-header-backup).

Skip `/persist/.snapshots`, which is old copies of all of the above, along with `/persist/var` and `/nix`. A rebuild brings those back.

## How

For the settings and secrets, run this with a USB stick plugged in, with its name in place of `STICK` (`ls /run/media/$USER` shows it):

```bash
ephemeral backup save /run/media/$USER/STICK
```

It saves `settings.json`, `hardware-configuration.nix`, `apps.json`, `smb-shares.json`, `backup.json` and the secrets above into one file, encrypted with a passphrase you pick, and prints how to restore it.

For your home folder, set up scheduled backups, below, or use Vorta or Pika Backup from `ephemeral apps` under Utilities. All three make encrypted, deduplicated Borg backups, so they can share a repository.

Test a restore now and then.

## Scheduled backups

The system backs up every 6 hours with [borgmatic](https://torsion.org/borgmatic/), as root, whether anyone is logged in or not. A run is skipped while a laptop is on battery, and one missed while it was off runs at the next start. It goes to a [Hetzner Storage Box](https://www.hetzner.com/storage/storage-box/), [BorgBase](https://www.borgbase.com/), another machine you can reach over SSH, or a folder such as a USB disk's.

```bash
ephemeral backup setup
```

It makes an SSH key for root and asks for a passphrase for the backups, both kept in `/persist/etc/borg`, readable only by root. Then it asks where the backups go, and shows the key to add at the storage box or BorgBase. `ephemeral backup setup --from-pass` takes the passphrase from Proton Pass instead, from the `password` field of the `borg` item in the `Personal` vault, or from another one given as `pass://VAULT/ITEM/FIELD`. Then, once:

```bash
ephemeral update                                         # puts the backups on the schedule
sudo borgmatic repo-create --encryption repokey-blake2   # once, for a new repository
sudo systemctl start borgmatic                           # the first backup, now
```

The repositories are in `backup.json` next to `settings.json`, which git ignores, since the address has your account name in it. `ephemeral backup setup add LABEL REPOSITORY` and `ephemeral backup setup remove LABEL` change it, and with none left, the schedule stops at the next `ephemeral update`. The first connection takes the server's host key, and later ones refuse a different one.

Keep the passphrase somewhere other than this machine: without it the backups can't be read. `ephemeral backup save` saves a copy.

### Against something with root on this machine

Root's key and the passphrase are on this machine, so whatever gets root here can delete the backups too, unless the server only lets that key add to them. Give it append-only access where the server can:

- **BorgBase**: pick append-only access when you add the key to the repository.
- **A server of your own**: put the key in its `authorized_keys` as `command="borg serve --append-only",restrict ssh-ed25519 AAAA…`. `ephemeral backup setup` prints the whole line.
- **Other storage**: look for an append-only or "no delete" option for the key. If there isn't one, a second copy somewhere this machine can't reach, such as a USB disk you keep unplugged, does the same job.

With append-only, borgmatic's pruning still runs, but archives it removes only really go once `borg compact` runs from a machine you trust with full access. Until then the repository keeps growing.

### What's in them

Your home folder, `/persist/etc` (the machine config and its secrets) and the Secure Boot keys, without caches and what can be fetched or built again: `.cache`, the trash, Steam's games, Flatpak and Podman's downloads, the language package managers' caches, `node_modules`, `.venv` and `.direnv`. A folder with a `CACHEDIR.TAG` file, as Rust's `target` has, or a `.nobackup` file you put there, is left out. [`modules/backup-patterns.lst`](../modules/backup-patterns.lst) has the full list.

To back up more, such as a server's data in `/persist/var/lib`, add lines in a module of your own. They're read before the built-in ones, so a `+` line keeps something they'd leave out:

```nix
{
  flake.modules.nixos.pc.ephemeral.backup.patterns = [
    "R /persist/var/lib/jellyfin"
    "! persist/var/lib/jellyfin/transcodes"
  ];
}
```

`ephemeral.backup.schedule` changes when it runs, as systemd's `OnCalendar`.

### Checking on them

`ephemeral doctor` says when the passphrase or key is missing, or the last run failed. Then:

```bash
journalctl -u borgmatic           # how the last runs went
sudo borgmatic list               # the archives
sudo borgmatic list --archive latest --find notes.txt
sudo mkdir -p /tmp/restore        # extract needs the folder to exist
sudo borgmatic extract --archive latest --path home/$USER/Documents --destination /tmp/restore
```

borgmatic keeps the last 24 runs, then one a day for a week, one a week for a month and one a month for six months, and checks the repository every two weeks.

## After a reinstall

Everything below comes from off the old disk: the stick with the file from `ephemeral backup save` and its passphrase, wherever your files were backed up, and your private repo. The order matters: your SSH key for the repo is in your home folder, which comes back in step 4.

1. Install with the same username, so your home folder's paths match.
2. Restore the file from `ephemeral backup save` over the new install. It puts back `settings.json`, `apps.json`, `backup.json` and the secrets:

   ```bash
   sudo -v && nix run nixpkgs#age -- -d <file> | sudo tar -C / -xf -
   ```

   If the hardware changed, keep the `hardware-configuration.nix` the installer just wrote: copy it out of `/persist/etc/nixos` first and back after.
3. Rebuild with `ephemeral update`. Your settings, apps and scheduled backups are back, with the backups' passphrase and key.
4. Restore your home folder: `sudo borgmatic extract` as above for scheduled backups, or Vorta or Pika Backup for theirs. That brings back `~/.ssh` too.
5. Put your own modules back from your private repo: move the installer's `/persist/etc/nixos` aside, clone the repo in its place, copy in the files from step 2 that git leaves out, and run `ephemeral update` again.
