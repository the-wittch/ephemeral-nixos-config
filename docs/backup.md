# Backups

Snapshots undo a delete, but they live on the same disk. A reinstall, a dead disk or a lost laptop takes them with everything else, so keep a copy somewhere else.

## What to back up

- **Your home folder.** All your files, and the settings of every app.
- **The machine config.** `/persist/etc/nixos` is best kept in a private git repo. `ephemeral backup save`, below, saves the whole folder, what git leaves out included, but not the repo's history.
- **Secrets you can't download again:** the Control D id, SMB and Wi-Fi passwords, the SSH host key, the Secure Boot keys, and the passphrase of your scheduled backups. They're root-only, so a backup app running as you can't read them; `ephemeral backup save` saves them too.
- **The LUKS header**, once, with [`ephemeral backup header`](features.md#luks-header-backup).

Skip `/persist/.snapshots`, which is old copies of all of the above, and `/nix`, which a rebuild brings back.

`/persist/var` is in between. Most of it is made again or quickly set up again, such as Bluetooth pairings, fingerprints, OpenSnitch's rules and Tailscale's login. Virtual machine disks and the volumes of Docker and of Podman run with `sudo` are in there too, and nothing brings those back, so [add them](#whats-in-them) if you have any.

## How

For the settings and secrets, run this with a USB stick plugged in, with its name in place of `STICK` (`ls /run/media/$USER` shows it):

```bash
ephemeral backup save /run/media/$USER/STICK
```

It saves `/persist/etc/nixos`, with your own modules, `settings.json` and `settings.from-pass.json`, and the secrets above into one file, encrypted with a passphrase you pick, and prints how to restore it.

For your home folder, set up scheduled backups, below, or use Vorta or Pika Backup from `ephemeral apps` under Utilities. All three make encrypted, deduplicated Borg backups, so they can share a repository.

Test a restore now and then.

## Scheduled backups

The system backs up every 6 hours with [borgmatic](https://torsion.org/borgmatic/), as root, whether anyone is logged in or not. A run is skipped while a laptop is on battery, and one missed while it was off runs at the next start. It goes to a [Hetzner Storage Box](https://www.hetzner.com/storage/storage-box/), [BorgBase](https://www.borgbase.com/), another machine you can reach over SSH, or a folder on another disk, plugged in when you add it. Give that disk a Linux file system such as ext4 or btrfs: the backups run as a service without root's right to write everywhere, and a FAT or exFAT stick mounted by the desktop is yours alone, so they're likely to fail there.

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

Your home folder, `/persist/etc` (the machine config and its secrets) and the Secure Boot keys, without caches and what can be fetched or built again: `.cache`, the trash, Steam's folder, Flatpak's apps, everything Podman keeps, the language package managers' caches, `node_modules`, `.venv` and `.direnv`. A folder with a `CACHEDIR.TAG` file, as Rust's `target` has, or a `.nobackup` file you put there, is left out. [`modules/backup-patterns.lst`](../modules/backup-patterns.lst) has the full list.

Two of those can hold something nothing brings back:

- **Steam's folder** has the save of any game without Steam Cloud, and what Windows games write into their own Windows folder (`steamapps/compatdata`, Proton's prefixes).
- **Podman's volumes** have the data of your containers, a database's too.

Add the ones that matter as below, or export them into your home folder.

To back up more, such as a server's data in `/persist/var/lib`, add lines in a module of your own. An `R` line adds a folder, and a `!` line leaves something in it out:

```nix
{
  flake.modules.nixos.pc.ephemeral.backup.patterns = [
    "R /persist/var/lib/jellyfin"
    "! persist/var/lib/jellyfin/transcodes"
  ];
}
```

For something inside a folder the built-in lines leave out, such as your Podman volumes, it takes both an `R` and a `+` line, the first with a slash in front and the second without:

```nix
{
  flake.modules.nixos.pc.ephemeral.backup.patterns = [
    "R /home/alice/.local/share/containers/storage/volumes"
    "+ home/alice/.local/share/containers/storage/volumes"
  ];
}
```

The same two lines with `.local/share/Steam/steamapps/compatdata/NUMBER/pfx/drive_c/users/steamuser` take the saves of one Windows game; the number is in its Steam store address. `sudo borgmatic list --archive latest --find` and a name shows whether something made it in.

A copy of a database or a virtual machine taken while it runs may not start again, so back up an export instead. For a volume, stop what uses it. A database can write a dump while it runs:

```bash
mkdir -p ~/exports
podman stop app && podman volume export app-data --output ~/exports/app-data.tar; podman start app
podman exec db pg_dumpall -U postgres > ~/exports/db.sql
```

The next backup has them, as they're in your home folder. To put them back:

```bash
podman volume create app-data && podman volume import app-data ~/exports/app-data.tar
podman exec -i db psql -U postgres < ~/exports/db.sql
```

Try that once into a volume with another name, so you know it works before you need it.

`ephemeral.backup.schedule` changes when it runs, as systemd's `OnCalendar`.

### Checking on them

`ephemeral doctor` says when the last run finished, and warns when the passphrase or key is missing, the last run failed, or none has finished for three days. Then:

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
2. Restore the file from `ephemeral backup save` over the new install. It puts back `/persist/etc/nixos`, with the release you were on, and the secrets. If the hardware changed, copy the `hardware-configuration.nix` the installer just wrote out of `/persist/etc/nixos` first, and back after:

   ```bash
   sudo -v && nix run nixpkgs#age -- -d <file> | sudo tar -C / -xf -
   ```

3. If you use `usePassSettings` and an older release saved the file, `settings.from-pass.json` isn't in it: log in with `pass-cli login` and run `ephemeral pass settings` first, or the rebuild goes by `settings.json` alone. Then rebuild with `ephemeral update`, and reboot if it asks for one. Your settings, apps and scheduled backups are back, with the backups' passphrase and key.
4. Restore your home folder. That brings back `~/.ssh` too. For scheduled backups, log out of the desktop, press Ctrl+Alt+F3, log in there, and pick the archive by its date. Don't use `latest`: the schedule is on again, so the newest one may be of the empty new home.

   ```bash
   sudo borgmatic list
   sudo borgmatic extract --archive NAME --path home/$USER --destination /
   ```

   For Vorta or Pika Backup, restore from the app.
5. Your own modules came back in step 2, unless an older release saved the file. The git history isn't in it: to go on with your private repo, move `/persist/etc/nixos` aside, clone the repo in its place, copy in the files git leaves out (`.gitignore` lists them), and run `ephemeral update` again.

### Without the file from `ephemeral backup save`

The Borg repository and its passphrase are enough. In place of steps 2 and 3:

1. Run `ephemeral backup setup`, type the passphrase the repository already has, and give the repository's address. Add the key it shows at the storage box or BorgBase.
2. Run `ephemeral update`. Leave out `borgmatic repo-create`: the repository is there already.

Then go on with step 4. The machine config is in the archive too, under `persist/etc/nixos`. The Control D id, the SMB passwords and the Wi-Fi networks are under `persist/etc`.
