# settings.json

`settings.json` only has to have `username`. Every other key has a default, used when it's left out. CI fails if a setting or a default changes without this table.

| key | default | what |
|-----|---------|------|
| `hostname` | `"nixos"` | the machine's name on the network |
| `username` | none | the one login user; the only one you have to set |
| `timeZone` | `"UTC"` | e.g. `Europe/Berlin` |
| `locale` | `"en_US.UTF-8"` | language, e.g. `de_DE.UTF-8` |
| `keyboardLayout` | `"us"` | e.g. `de`, or `us,de` for two; also used at the LUKS prompt |
| `keyboardVariant` | `""` | e.g. `nodeadkeys` |
| `diskDevice` | `"/dev/nvme0n1"` | the whole disk, not a partition |
| `swapSize` | `"16G"` | the swap file size |
| `desktop` | `"plasma"` | `plasma`, `gnome`, `niri` or `umbriel`, or `none` for a headless server, which needs `server` |
| `profile` | `"full"` | `full` (everything in these docs) or `minimal` (the installer's small install) |
| `nvidia` | `"none"` | `none`, `open` (RTX 20 / GTX 16 series and newer) or `legacy` (GTX 900 / 10 series) |
| `extras` | `false` | the extra shell tools listed in the [README](../README.md): atuin, fzf, bat, fastfetch and more |
| `laptop` | `false` | thermald on Intel, battery reporting, screen rotation and light sensors |
| `fingerprint` | `false` | fingerprint login and sudo |
| `batteryChargeLimit` | `null` | stop charging the battery at this percentage, 50 to 100, where the firmware lets the kernel set it; `null` charges to 100% ([Laptops](features.md#laptops-and-fingerprint-login)) |
| `secureBoot` | `false` | Secure Boot with keys made on this machine; it needs steps in the firmware, see [Secure Boot](security.md#secure-boot) |
| `tpmUnlock` | `false` | unlock the disk with the TPM and a PIN, the passphrase as the fallback; needs `secureBoot`, and `ephemeral setup` sets it, see [TPM unlock](security.md#tpm-unlock) |
| `useControlD` | `false` | DNS over TLS through Control D, with your own resolver id; can't be on with `encryptedDns` |
| `encryptedDns` | `"none"` | `none` (the network's DNS, not encrypted), `cloudflare`, `quad9` or `adguard`: DNS over TLS to that provider. `custom` uses the servers in `customDns` |
| `customDns` | `[]` | DNS over TLS servers for `custom`, each as `address#name`, e.g. `194.242.2.2#dns.mullvad.net` |
| `useTailscale` | `false` | the Tailscale VPN |
| `server` | `false` | a server: SSH on for the keys in `sshKeys`, no sleep, and the disk unlocked over SSH after a reboot. See [Servers](servers.md) |
| `sshKeys` | `[]` | SSH public keys that may log in, such as `"ssh-ed25519 AAAA… you@laptop"`; a server needs at least one |
| `useOpenSnitch` | `true` | OpenSnitch asks before programs connect out |
| `flatpakUpdates` | `true` | update the Flatpak apps once a week (full system with a desktop) |
| `usePassSettings` | `false` | merge settings from Proton Pass; goes away in the next major version |
| `passSettingsVault` | `"Personal"` | the vault `ephemeral pass settings` reads, for `usePassSettings` |
| `passSettingsItem` | `"nixos-settings"` | the item in it |
| `usePassSshAgent` | `false` | the Proton Pass SSH agent at login, serving the keys in `passSshVault` |
| `passSshVault` | `"Personal"` | the vault with your SSH keys |

Rebuild after changing a key. `ephemeral setup` asks about the usual ones. Values are checked on the rebuild: a disk has to be a `/dev/` path, swap a size like `16G`, and vault names can't contain quotes, `$`, backticks or backslashes, since some of them end up in shell scripts. Since v4.0.0, the older `settings.nix`, `settings.from-pass.nix` and `smb-shares.nix` aren't read. If one is still there without its `.json`, the rebuild stops and prints the command that converts it, for example:

```bash
cd /persist/etc/nixos
nix eval --json --file settings.nix | nix run nixpkgs#jq -- . > settings.json
rm settings.nix
```

All the helper commands edit JSON with `jq`, so nothing they write is ever evaluated as Nix code.
