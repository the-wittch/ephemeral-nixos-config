# The first hour

1. **Log in.** If you picked the small install, run `ephemeral setup` first and choose the full system. `ephemeral setup` is also how you change the options you picked later.
2. **Run `ephemeral doctor`** to see that everything is as it should be. It says how to fix anything that isn't.
3. **Run `ephemeral apps`** and tick the apps you want, if you didn't pick them during the install.
4. **Allow what you use.** OpenSnitch, if you kept it on, asks when a program connects out. Pick **forever** in the prompt for the ones you use, or it asks again after a restart. If something can't connect later, check its rules.
5. **Keeping your SSH keys in a password manager?** For Proton Pass, run `pass-cli login`, then log out and back in. For Bitwarden or 1Password, open the app and turn its [SSH agent](features.md#ssh-agent) on.
6. **Back up the LUKS header** to a USB stick, once: `ephemeral backup header /run/media/$USER/STICK/luks-header.img`, with the stick's name in place of `STICK`. Without it, a damaged header loses the whole disk.
7. **Save what a reinstall needs**, to the same stick or anywhere off this disk: `ephemeral backup save /run/media/$USER/STICK`. It keeps your config with its settings and modules, Wi-Fi and SMB passwords, and the machine's keys, encrypted with a passphrase you pick. Your files need [backups](backup.md) of their own.
8. **Keep the config in git.** After the install the folder belongs to root, so run `ephemeral update` once first and say yes when it offers to make it yours. Then:

   ```bash
   cd /persist/etc/nixos && git init && git add -A && git commit -m "my machine"
   ```

   Push it to a private repo. `settings.json` stays out of git on its own.

## Good to know

- Each boot starts with a fresh `/`, and the previous one is deleted at the next boot or after about a day. Your home folder is kept; `ephemeral persistence` shows what else is, folder by folder, and [Keeping things across reboots](persistence.md) says how to add to it.
- Rebuild after any change with `ephemeral update`.
- `passwd` doesn't stick. Change your password with `ephemeral password`.
- A rebuild broke something? `ephemeral update --previous` goes back. See [When something breaks](troubleshooting.md).
- Check a change builds with `ephemeral update --check` before switching to it, or try it in a VM first with `nix run path:/persist/etc/nixos#vm`.
- `ephemeral` on its own lists every command, and `ephemeral tui`, or **Ephemeral** in the app menu, opens them as a menu.
