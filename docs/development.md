# Working on this repo

| path | what |
|------|------|
| `modules/` | what machines get: every file is one feature, loaded by import-tree |
| `flake/` | this repo's own outputs, which machines never load: checks, formatter, `lib.mkFlake` and this repo's `nixos` host |
| `modules/host-builder.nix` | builds machines from `settings.json` |
| `modules/aspects.nix` | `ephemeral.aspects`: the shared modules with a key, for modules that import each other |
| `modules/ephemeral-root.nix`, `modules/persist.nix` | how `/` is reset at every boot, and what survives it |
| `modules/first-boot.nix` | what the small install (profile `minimal`) has instead of the full system |
| `modules/vm.nix` | the VM used by `nix run .#vm` and the boot test |
| `modules/settings/` | the settings options with their defaults (`_schema.nix`), and the loader that checks `settings.json` against them |
| `modules/desktop/` | Plasma, GNOME, niri, Umbriel, `none` for a server without a screen, the Noctalia shell niri and Umbriel share with the Ephemeral panel, and the Ephemeral app for the other two |
| `modules/dotfiles/` | Home Manager dotfiles |
| `modules/packages/` | the helper commands, and `app-catalog`, which the installer reads |
| `modules/apps/` | the app catalog for `ephemeral-apps`, one file per category |
| `flake/tests/` | the VM tests (boot, upgrade, disk layout, desktops, switching profiles) and the helper command tests |
| `tests/` | machines CI evaluates (each desktop with both profiles, each optional feature, and settings that have to be refused), and `upgrade/previous.json` and `upgrade/major.json`, the releases the upgrade tests start from |
| `docs/` | the user docs; the README links each page |
| `scripts/` | the helper commands' source and the secret scanner; `scripts/lib/` has what they share |

The installer adds no modules to the machines it installs: its `flake.nix` is the machine flake from the [README](../README.md#rebuild-and-update), pinned to a release of this repo. A change here reaches new installs once the installer pins a release with it.

Each helper command is a Bash script. `modules/packages/packages.nix` builds it with `writeShellApplication`, with `modules/packages/_prelude.nix` in front of it: the settings rules and menus the scripts need, as shell variables, then every file in `scripts/lib/`. The script tests run the scripts with the same prelude. So the commands share one way of finding the flake, reading settings, writing files, checking release tags and asking questions:

| file | what |
|------|------|
| `core.sh` | `die`, `usage_error` (exit 2), `require_tty`, and `ask`, which is a no without a terminal |
| `form.sh` | the questions and answers of the commands with a screen of their own |
| `controld.sh` | where the Control D id is, what one looks like, and putting a new one in use |
| `flake.sh` | the flake folder, `settings.json`, writing into the flake atomically, and the secret check |
| `release.sh` | the release a flake pins, the newest one, and comparing them |
| `files.sh` | writing a root-only file from a pipe, and checking a backup goes somewhere that outlives this disk |
| `apps.sh` | the rules for `apps.json`, without the screens |
| `tpm.sh` | the firmware's Secure Boot state, whether there's a TPM, and enrolling or removing the disk's TPM slot |

A command's `deps` in `packages.nix` lists every tool it runs, the ones the `scripts/lib/` functions it calls run included. Five come from the system instead and aren't listed: `sudo`, which has to be the setuid wrapper in `/run/wrappers`, `nix` and `systemctl`, which have to match the running daemon and systemd, and `systemd-cryptenroll` and `systemd-creds`, which have to match the systemd in the initrd that unlocks the disk or opens the sealed SSH key. The commands with questions stop when there's no terminal rather than do nothing. `ephemeral setup`, `ephemeral apps` and `ephemeral shares` have a screen of their own; the others use gum.

The screen is part of `scripts/ephemeral`, and only shows and collects. The script starts it with the `--screen` option of `ephemeral`, which `--help` leaves out, and the screen runs the script again: with `--form` it prints its questions as JSON, and with `--check` it reads the answers on standard input and prints what's wrong with each, or what they'd change. Neither saves anything or needs a terminal. `ephemeral apps` only has `--form`, since its screen offers nothing it would refuse. What was picked comes back on file descriptor 3, and the script checks it once more, saves it and rebuilds. What's saved is what the review showed: when `settings.json` or `smb-shares.json` was changed meanwhile, the script stops instead. So the rules are only in the script. Answers go through pipes, never into arguments, the environment or a file, since one can be a password.

Turn on the git hooks once per clone:

```bash
git config core.hooksPath .githooks
```

They refuse machine files (`settings.json`, `smb-shares.json`, `hardware-configuration.nix`), `modules/local/`, credentials, private keys and API tokens. pre-push checks every commit you're pushing, so a secret that was added and later deleted is still caught, and CI scans the whole history. `SKIP_SECRET_CHECK=1` skips them on purpose.

On every pull request, CI runs the secret scan, the link check (`scripts/check-links.py`), actionlint and zizmor on the workflows, shellcheck, shfmt (`-i 2 -ci`) and nixfmt. Then `.github/eval-checks.sh` evaluates every check and builds the ones that don't boot a VM, which takes a few minutes. Among them:

- `features-eval` evaluates a machine with each optional feature on by itself, and one with all of them, and checks each really is on.
- `exposure-eval` checks every desktop and profile for an open port, SSH, a root password, users that can change outside the config, and OpenSnitch turned off where it should be on. A server may have port 22 open, and only with keys.
- `sandbox-eval` finds each root service a file in `modules/` defines, and fails on one without the sandbox unless `flake/checks-security.nix` says why.
- `settings-reject` checks that bad `settings.json` values stay refused: an unknown desktop, a disk path with `..`, a vault name with `$`, an old `settings.nix`. They go through the loader a machine uses. It also checks that a `settings.json` from before 7.0.0 keeps its DNS.
- `without-stylix` evaluates every desktop with the theme turned off.
- `ci-scripts` runs the scripts in `.github/` that a wrong answer from would show only at a release: `changed.sh`, `changelog-add.sh` and `vm-tests.sh`.
- `docs-examples` loads every `nix` block in `docs/` into a GNOME machine on the full profile and evaluates it. So each block has to be a whole module for `modules/`, and they can't contradict each other; show a fragment in a `text` block instead.
- `scripts` builds every command, and with them `scripts/ephemeral`, whose Go tests run in the build: every word in the `tools` table reaching its command with its arguments untouched, exit codes, mistakes, the small install, the explorer, the menu and the commands' screens driven without a terminal (folders, filters, search, going to a path, going back to a question, a refused answer, errors, help, every line fitting at any size), and the colours' contrast. `gofmt` and `go vet` run there too. To work on it: `nix shell nixpkgs#go -c go test ./...` in `scripts/ephemeral`.
- `scripts-behaviour` runs `ephemeral-update`, `ephemeral-passwd`, `ephemeral-doctor` and `ssh-pubs-from-pass` against fake `curl`, `nh`, `sudo`, `systemctl` and `fwupdmgr`: what gets offered, what gets refused, which secrets stop a rebuild, that a bad password never replaces the old one, what the persistence explorer's engine classifies, backs up and audits on a fake machine, what the audit reports, and what the doctor says about Secure Boot, the TPM and firmware updates. It also answers for the screens of `ephemeral setup`, `ephemeral apps` and `ephemeral shares`, and checks what gets saved. Then it runs those three with their real screens, pressing keys in a terminal, so the two halves can't drift apart. The `scripts/lib/` functions are tested on their own, and every command's `--help`, its refusal of an unknown option (exit 2, nothing run), and that the ones with questions stop without a terminal.
- the installer still evaluates against this code, so a change that would break it shows before the installer moves to the release. When a major version needs changes there too, push them to a branch of the installer named after it, such as `v7`, and this uses that branch until it's merged.
- `noctalia-plugin` lints the Ephemeral panel with Noctalia's own linter, runs `luau-analyze` on its scripts, and checks its `plugin_api` is one the Noctalia in nixpkgs still loads, read from that Noctalia's source, so an update that would drop the panel fails here. It also runs the panel and the launcher against a Noctalia made of tables, `flake/tests/_noctalia-plugin.luau`: what they show for each answer a command can give, late and broken ones too, and what they run. Some of those answers come from the real commands, run on the small machine `flake/tests/_small-machine.sh` makes.
- `branding` draws the icons and wallpapers and measures them: the snowflake is there and has its hole at every icon size, on its tile and as a symbolic icon, the icon stands out from its tile, and each wallpaper comes out at a wide, an ordinary and a tall size with its snowflake there.
- `palette` measures the pairs of colours the interfaces use, and fails when `docs/palette.md` is behind the token file.
- `ephemeral-desktop` builds the Ephemeral app, whose tests click through its window on an X server without a screen, with a runner that writes down what would be run. Then the same window runs the real commands on that small machine: it checks paths, and adds an app and takes it back.

When only docs changed (Markdown, `docs/`, the license, issue templates), the secret scan, the link check and the check that the commands and settings the docs name exist are all that run; `.github/changed.sh` decides, and counts a change inside a `nix` block in `docs/` as code, since `docs-examples` evaluates it. The boot tests run on manual runs, and on a pull request once you add the `boot-test` label. They always run on pull requests from a `release/v…` branch, so every release is boot-tested before it's merged:

- `boot` boots the full profile three times with a wiped root and checks services, persistence, snapshots, the kernel hardening, theming and the LUKS header backup.
- `boot-minimal` boots the first-boot system twice and checks the wipe, the login screen, that nothing failed, and that the boot splash draws its passphrase prompt.
- `upgrade` boots a machine on the previous release (`tests/upgrade/previous.json`) and switches it to the current code. `upgrade-major` does the same from the first release of the current major version (`tests/upgrade/major.json`), since `ephemeral update` moves a machine straight to the newest release however many it skips. The weekly release moves `previous.json`; move `major.json` by hand when a new major version comes out.
- `disk` formats a VM disk with the real layout (LUKS, btrfs, the rollback the other tests switch off), checks the wipe and what survives it, that a newly kept path keeps what was in it, then deletes `root-blank` and brings it back with the steps `ephemeral doctor --fix-root-reset` runs.
- `secure-boot` turns `secureBoot` on after an update from the previous release, boots with Secure Boot enforced, also from the fallback path alone, and checks Limine refuses a changed kernel or a changed menu, and that a boot loader without the menu's checksum isn't signed.
- `root-reset` runs the script that resets `/` on a scratch disk, from every state an interrupted reset can leave, with each command in it failing or cut off in turn, and on a full disk. After each there has to be a root to boot, with the last boot's files still there. Four VMs share the work.

Beside them:

- `desktop-build` builds every desktop and most feature hosts, a job per desktop. `boot-test` runs `boot`, `boot-minimal`, `root-reset` and `disk`. The other tests run in three `more-boot-tests` jobs, grouped so each takes about as long as `boot-test`. `.github/vm-tests.sh` runs them, goes on after one that fails, and gives a test whose VM never started a second try.
- `desktop-boot-gnome`, `-plasma`, `-niri` and `-umbriel` boot each desktop, log in through autologin, and check that no user service fails. On Plasma they also check that the colours follow the wallpaper, and on niri and Umbriel that Noctalia starts with the Ephemeral plugin loaded and that the panel can read the snapshot dates. On Umbriel, which the VM can draw, the test also opens each tab of the panel, reads its words off the screen, fails on an error from it, and adds an app and takes it back. On GNOME and Plasma it does that in the Ephemeral app, opened from the menu: every page, a path, an app, a path handed to a terminal, and nothing left running once it's closed.
- `upgrade-boot` and `upgrade-boot-major` boot the current code on the `/persist` a VM of each of those releases wrote, then that release again on what the current code left.
- `profile-switch` switches a running small install to the full system, as `ephemeral-setup` does, then back.
- `network-filter` checks OpenSnitch against a second machine: what it blocks, what the guard holds back at boot and after a crash, and that a requested stop lets traffic through, even when the daemon dies on the way out.
- `tpm-unlock` unlocks a LUKS root with a software TPM and a PIN, then with the passphrase once wrong PINs have locked the TPM out.
- `remote-unlock` unlocks a server's LUKS root over SSH from a second machine, with the host key the boot loader adds to the initrd, then logs in with a key and has a password refused. `remote-unlock-sealed` does the same with that key sealed to a software TPM.
- `backups` backs up over SSH to a second machine, as a storage box, with the key and passphrase `backup-setup` made, then checks the archive has what the patterns keep and none of what they leave out, that the restore `docs/backup.md` gives brings a folder back with its owner and mode, and that a repository with damaged data fails its check.

## The app and the panel

What `modules/desktop/noctalia-plugin` does on niri and Umbriel, `modules/desktop/app` does on GNOME and Plasma. A rule belongs in the command they both ask, never in one of them. When you change one:

- Put what it needs to know in the command's JSON, as a field that can be missing, with a test in `flake/tests/_scripts.sh`. Raise `version` only when an old reader would get it wrong.
- Read it in `lib.luau` and in the app's `contracts.py`. Both refuse an answer they can't read, and neither shows a 0 for something it doesn't know.
- Words both use go in the panel's `translations/en.json`, which the app is built with. Its own `en.json` has only what differs.
- What opens in a terminal goes in the app's `actions.py`, as a name in its list.
- Make the same change on the other side, or say in the pull request why it isn't needed there.
- Run `noctalia-plugin`, `ephemeral-desktop` and `scripts-behaviour`, then `desktop-boot-gnome`, `-plasma` and `-umbriel`, and look at the screenshots they leave.

To work on the app without building it, run its tests from `modules/desktop/app/tests` with `PYTHONPATH` set to the folder above, and `EPHEMERAL_DESKTOP_SHARE` to one with the `words.json` that `_package.nix` makes.

## What blocks a release

`main` takes nothing that hasn't passed `check`, `boot-test`, the four `desktop-build` jobs and the three `more-boot-tests` jobs: a ruleset requires each of them by name, so renaming or regrouping one means changing the ruleset too. The VM tests run for every release pull request, from `release.sh` (my own release script, kept in a private repo) or the weekly workflow, by the name of its branch, and `release.sh` won't merge until they've really run rather than shown as skipped. Release tags can't be moved once pushed, and one is only deleted by hand, after 90 days ([ARCHITECTURE.md](../ARCHITECTURE.md#releases-and-updates)). The installer has its own gates, an install onto a VM disk and a boot of the ISO among them, in its [development notes](https://github.com/the-wittch/ephemeral-nixos/blob/main/docs/development.md).

## Checked by hand

These need real hardware or a person, so no test covers them:

- Secure Boot on real firmware. The VM test uses OVMF, and firmware differs: some hides its variables from Linux, some won't take keys over its own.
- TPM and PIN unlock with a hardware TPM. The VM tests use a software TPM.
- How the desktops look: the tests log in, but only read the words of the panel on Umbriel and of the app on GNOME and Plasma. Log in on each desktop a release changes, and look at the theme, the bar and the panel (on niri no test sees it at all) or the app, with its file dialogs and a screen reader, which no test uses.
- Suspend and resume, fingerprint readers, NVIDIA and hybrid graphics, and Wi-Fi, which [the installer's hardware page](https://github.com/the-wittch/ephemeral-nixos/blob/main/docs/hardware.md) lists as untested.

## Running the checks

To run the checks locally, use the same script as CI:

```bash
echo '{"username": "nixuser"}' >settings.json
cp hardware-configuration.example.nix hardware-configuration.nix
.github/eval-checks.sh
```

`--no-build` only evaluates them. Don't run a plain `nix flake check`: it evaluates every check in one process, which needs more than 16 GB of memory and can freeze a laptop. A check you add is picked up by the script on its own.

Build the VM tests one at a time:

```bash
for t in boot boot-minimal upgrade upgrade-major disk root-reset secure-boot desktop-boot-gnome desktop-boot-plasma desktop-boot-niri desktop-boot-umbriel upgrade-boot upgrade-boot-major profile-switch network-filter tpm-unlock remote-unlock remote-unlock-sealed backups; do
  nix build "path:.#checks.x86_64-linux.$t" -L --no-link
done
```

Building `checks.x86_64-linux.<test>.driver` instead type-checks a test's script the way CI does, without starting a VM. A new VM test gets a `globalTimeout` of about three times what it usually takes, 10 minutes at least, and its entry in `ci.yml` a limit in minutes the same way, building included, so a test that hangs fails in minutes.

`desktop-parity` checks that each desktop's full and minimal variants agree on the login manager, keyring, wallet, first-login wizard and persisted folders. A difference has to be fixed or listed in `allowedDrift` in `flake/checks.nix` with its reason, and a listed difference that's gone fails the check too.

Before a change that should only move code, record every host's system, then compare after it:

```bash
.github/drv-diff.sh save /tmp/before.json
# make the change
.github/drv-diff.sh compare /tmp/before.json
```

Every host should say `same`. For one that changed, `nix-diff` shows what.
