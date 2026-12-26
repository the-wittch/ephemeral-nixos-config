# A scheduled backup over SSH to a second machine standing in for a storage box: backup-setup makes
# root's key and keeps the passphrase, borgmatic runs as the timer would start it, and the archive
# holds what the built-in patterns say and nothing they leave out; it restores, and damage is caught.
{ config, ... }:
let
  nixos = config.ephemeral.aspects.nixos;
  backup = import ../../modules/_backup.nix;
in
{
  perSystem =
    { pkgs, config, ... }:
    {
      checks.backups = pkgs.testers.runNixOSTest {
        name = "backups";
        # the service waits a minute before it starts
        globalTimeout = 900;
        node.pkgsReadOnly = false;

        nodes.machine =
          { lib, ... }:
          {
            imports = [
              nixos.vm
              nixos.pc
            ];
            ephemeral.settings = {
              hostname = "machine";
              username = "alice";
              diskDevice = "/dev/vda";
              swapSize = "1G";
            };
            ephemeral.backupRepositories = [
              {
                label = "box";
                path = "ssh://borg@storage/./repo";
              }
            ];
            environment.systemPackages = [
              config.legacyPackages.ephemeralTools.backup-setup
              config.legacyPackages.ephemeralTools.ephemeral-doctor
              pkgs.jq
            ];
            boot.consoleLogLevel = lib.mkForce 7;
          };

        nodes.storage = {
          services.openssh.enable = true;
          users.users.borg = {
            isNormalUser = true;
            home = "/home/borg";
          };
        };

        testScript = ''
          start_all()
          machine.wait_for_unit("multi-user.target")
          storage.wait_for_unit("sshd.service")

          with subtest("backup-setup makes root's key and keeps the typed passphrase root-only"):
              # with a repository already there, it only asks for the passphrase
              machine.succeed(
                  "mkdir -p /tmp/flake && touch /tmp/flake/flake.nix",
                  "echo '[{\"label\": \"box\", \"path\": \"ssh://borg@storage/./repo\"}]' > /tmp/flake/backup.json",
              )
              # in a terminal, as it asks there; each answer waits for its question, since sudo takes
              # in what was typed before it while it runs
              machine.succeed(
                  "{ sleep 5; echo 'correct horse'; sleep 2; echo 'correct horse'; }"
                  " | script -qec 'FLAKE_DIR=/tmp/flake backup-setup' /dev/null >&2"
              )
              assert machine.succeed("stat -c '%a %U' ${backup.dir} ${backup.dir}/passphrase ${backup.dir}/ssh_key").split() == [
                  "700", "root", "600", "root", "600", "root"
              ]
              pub = machine.succeed("cat ${backup.dir}/ssh_key.pub").strip()
              # restricted to borg and its repository, as a storage box does it
              storage.succeed(
                  "install -d -m 700 -o borg -g users /home/borg/.ssh",
                  f"echo 'command=\"${pkgs.borgbackup}/bin/borg serve --restrict-to-path /home/borg/repo\",restrict {pub}'"
                  " > /home/borg/.ssh/authorized_keys",
                  "chown borg /home/borg/.ssh/authorized_keys && chmod 600 /home/borg/.ssh/authorized_keys",
              )

          with subtest("the timer runs every 6 hours"):
              assert "00/6:00:00" in machine.succeed("systemctl show -p TimersCalendar --value borgmatic.timer")

          with subtest("a backup over SSH has what the patterns keep, and none of what they leave out"):
              machine.succeed(
                  "install -d -o alice /home/alice/Documents /home/alice/Downloads /home/alice/.cache/x"
                  " /home/alice/code/node_modules/dep /home/alice/later",
                  "echo notes > /home/alice/Documents/notes.txt && chown alice:users /home/alice/Documents/notes.txt && chmod 640 /home/alice/Documents/notes.txt",
                  "echo file > /home/alice/Downloads/file.iso",
                  "echo cache > /home/alice/.cache/x/c",
                  "echo dep > /home/alice/code/node_modules/dep/index.js",
                  "echo main > /home/alice/code/main.rs",
                  "touch /home/alice/later/.nobackup && echo later > /home/alice/later/draft",
                  "mkdir -p /persist/etc/nixos && echo '{}' > /persist/etc/nixos/settings.json",
              )
              machine.succeed("borgmatic repo-create --encryption repokey-blake2 >&2")
              machine.succeed("systemctl start borgmatic.service")
              assert machine.succeed("systemctl show -p Result --value borgmatic.service").strip() == "success"
              listed = machine.succeed("borgmatic list --archive latest --short").split()
              for kept in [
                  "home/alice/Documents/notes.txt",
                  "home/alice/Downloads/file.iso",
                  "home/alice/code/main.rs",
                  "persist/etc/nixos/settings.json",
              ]:
                  assert kept in listed, f"{kept} isn't in the backup"
              for left in [
                  "home/alice/.cache/x/c",
                  "home/alice/code/node_modules/dep/index.js",
                  "home/alice/later/draft",
                  "persist/etc/borg/passphrase",
                  "persist/etc/borg/ssh_key",
              ]:
                  assert left not in listed, f"{left} is in the backup"
              storage.succeed("test -d /home/borg/repo/data")

          with subtest("the last backup is the one that ran, not one skipped as on battery"):
              last = "ephemeral-doctor persistence --json --path / | jq -r .backup.last_success"
              ran = machine.succeed(last).strip()
              assert ran != "null", "the finished backup isn't seen"
              machine.succeed(
                  "sleep 2; mkdir -p /run/systemd/system/borgmatic.service.d",
                  "printf '[Unit]\\nConditionPathExists=/nonexistent\\n' > /run/systemd/system/borgmatic.service.d/skip.conf",
                  "systemctl daemon-reload && systemctl start borgmatic.service",
              )
              assert machine.succeed("systemctl show -p ConditionResult --value borgmatic.service").strip() == "no"
              assert machine.succeed(last).strip() == ran, "a skipped run counted as a backup"
              machine.succeed("rm -r /run/systemd/system/borgmatic.service.d && systemctl daemon-reload")

          with subtest("the documented restore brings a folder back with its owner and mode, and a damaged repository fails its check"):
              # the two commands docs/backup.md gives
              machine.succeed("mkdir -p /tmp/restore && borgmatic extract --archive latest --path home/alice/Documents --destination /tmp/restore >&2")
              assert machine.succeed("cat /tmp/restore/home/alice/Documents/notes.txt").strip() == "notes"
              owner = machine.succeed("stat -c '%U %G %a' /tmp/restore/home/alice/Documents/notes.txt").strip()
              assert owner == "alice users 640", f"restored as {owner}"
              # --force: borgmatic otherwise skips a check that ran within its two weeks
              machine.succeed("borgmatic check --force >&2")
              # overwrite a few bytes inside the biggest segment, as a failing disk on the storage box would
              storage.succeed(
                  "f=$(find /home/borg/repo/data -type f -size +1k -printf '%s %p\\n' | sort -n | tail -n 1 | cut -d' ' -f2)"
                  " && test -n \"$f\" && printf 'garbage' | dd of=\"$f\" bs=1 seek=512 conv=notrunc status=none"
              )
              machine.fail("borgmatic check --force --only repository >&2")

          with subtest("the repository's host key is kept, and its cache is on /persist"):
              machine.succeed("grep -q storage ${backup.dir}/known_hosts")
              machine.succeed("test -n \"$(ls -A /persist/var/lib/borg)\"")
        '';
      };
    };
}
