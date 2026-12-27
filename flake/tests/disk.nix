# The real layout on a real disk: LUKS, the btrfs subvolumes and the rollback, which the
# other tests turn off. Also breaks the rollback on purpose and fixes it the way
# ephemeral-doctor --fix-root-reset does.
{ config, inputs, ... }:
let
  nixos = config.ephemeral.aspects.nixos;
in
{
  perSystem =
    {
      lib,
      pkgs,
      self',
      ...
    }:
    let
      installed = inputs.nixpkgs.lib.nixosSystem {
        modules = [
          nixos.base
          {
            nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
            ephemeral.settings = {
              hostname = "disktest";
              username = "alice";
              diskDevice = "/dev/vda";
              swapSize = "256M";
            };
            boot.consoleLogLevel = lib.mkForce 7;
            # the base profile doesn't install the commands; previous is tested with it
            environment.systemPackages = [ self'.legacyPackages.ephemeralTools.ephemeral-doctor ];
            # disko installs from a VM with no firmware variables to write, and boots the disk
            # with fresh ones. Limine still goes to its own folder, as on a real machine, so the
            # boot shows the fallback copy starts it.
            boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
            boot.loader.limine.efiInstallAsRemovable = false;
            # for "a newly kept path keeps what was in it", which needs the real rollback
            preservation.preserveAt."/persist" = {
              directories = [
                {
                  directory = "/var/lib/carry-test";
                  user = "alice";
                  group = "users";
                  mode = "0750";
                }
                "/var/lib/carry-taken"
              ];
              files = [ "/var/lib/carry-test.conf" ];
            };
          }
        ];
      };
      passphrase = "secretsecret";
      layout = import ../../modules/_disko-layout.nix {
        device = "/dev/vda";
        swapSize = "256M";
      };
    in
    {
      # it usually takes 5 minutes; makeDiskoTest has no argument for the limit
      checks.disk =
        (inputs.disko.lib.testLib.makeDiskoTest {
          inherit pkgs;
          name = "ephemeral";
          # makeDiskoTest writes the passphrase there for formatting; booting asks for it
          disko-config.disko.devices = lib.recursiveUpdate layout {
            disk.main.content.partitions.luks.content.passwordFile = "/tmp/secret.key";
          };
          inherit (installed) extendModules;
          bootCommands = ''
            machine.wait_for_console_text("assphrase")
            machine.send_console("${passphrase}\n")
          '';
          # makeDiskoTest's own script already imports shlex
          extraTestScript = ''
            def reboot():
                machine.shutdown()
                machine.start()
                machine.wait_for_console_text("assphrase")
                machine.send_console("${passphrase}\n")
                machine.wait_for_unit("multi-user.target")

            def top_level(cmd):
                machine.succeed(
                    "mkdir -p /mnt/btrfs && mount -o subvolid=5 /dev/mapper/cryptroot /mnt/btrfs"
                    f" && {cmd}; status=$?; umount /mnt/btrfs; exit $status"
                )

            machine.wait_for_unit("multi-user.target")

            with subtest("firmware with no boot entries starts Limine from the fallback path"):
                machine.succeed("test -s /boot/limine/limine.conf")
                machine.succeed("cmp /boot/EFI/BOOT/BOOTX64.EFI /boot/EFI/limine/BOOTX64.EFI")
                machine.fail("test -e /boot/loader/loader.conf")

            with subtest("the first boot reset /"):
                machine.succeed("systemctl is-active --quiet root-reset-check.service")
                assert machine.succeed("findmnt -n -o FSROOT /").strip() == "/root"

            with subtest("LUKS2 with argon2id, discards passed through, and the btrfs layout as designed"):
                dump = "cryptsetup luksDump /dev/disk/by-partlabel/disk-main-luks"
                machine.succeed(f"{dump} | grep -Eq '^Version:[[:space:]]+2$'")
                machine.succeed(f"{dump} | grep -Eq 'PBKDF:[[:space:]]+argon2id'")
                machine.succeed("cryptsetup status cryptroot | grep -q discards")
                subvols = set(machine.succeed(
                    "mkdir -p /mnt/btrfs && mount -o subvolid=5 /dev/mapper/cryptroot /mnt/btrfs"
                    " && btrfs subvolume list -o /mnt/btrfs | awk '{ print $NF }'; umount /mnt/btrfs"
                ).split())
                want = {"root", "root-blank", "nix", "persist", "log", "swap"}
                assert want <= subvols, f"subvolumes missing: {want - subvols}"
                top_level("btrfs property get -ts /mnt/btrfs/root-blank ro | grep -qx ro=true")
                for mnt in ["/", "/nix", "/persist", "/var/log"]:
                    opts = machine.succeed(f"findmnt -no OPTIONS {mnt}").strip().split(",")
                    assert "noatime" in opts and any(o.startswith("compress=zstd") for o in opts), f"{mnt}: {opts}"
                boot = machine.succeed("findmnt -no OPTIONS /boot").strip()
                assert "fmask=0077" in boot and "dmask=0077" in boot, f"/boot is readable by users: {boot}"
                machine.succeed("swapon --show=NAME --noheadings | grep -qx /.swapvol/swapfile")

            with subtest("subvolumes made inside /, nested two deep, are removed too, as containers make them"):
                machine.succeed("btrfs subvolume create /nested && btrfs subvolume create /nested/inner")
                machine.succeed("touch /nested/inner/was-here")
                reboot()
                machine.fail("test -e /nested")
                machine.succeed("systemctl is-active --quiet root-reset-check.service")

            # as a reset that stopped between making the new root and swapping it in leaves things
            with subtest("a root-new left from an interrupted reset is replaced, and the reset goes on"):
                top_level("btrfs subvolume create /mnt/btrfs/root-new && touch /mnt/btrfs/root-new/stale")
                reboot()
                machine.succeed("systemctl is-active --quiet root-reset-check.service")
                machine.fail("test -e /stale")
                top_level("test ! -e /mnt/btrfs/root-new")

            # older releases renamed root away before the new one took its place
            with subtest("a reset cut off with no root left keeps the last boot's /, and the next one goes on"):
                machine.succeed("touch /before-the-cut")
                top_level(
                    "btrfs subvolume delete -R /mnt/btrfs/root-prev"
                    " && mv -T /mnt/btrfs/root /mnt/btrfs/root-prev"
                    " && btrfs subvolume snapshot /mnt/btrfs/root-blank /mnt/btrfs/root-new"
                )
                reboot()
                machine.succeed("systemctl is-active --quiet root-reset-check.service")
                machine.fail("test -e /before-the-cut")
                listed = machine.succeed("ephemeral-doctor previous").splitlines()
                assert "/before-the-cut" in listed, listed
                top_level("test ! -e /mnt/btrfs/root-new")

            with subtest("subvolumes nested past any depth, or under a name with a newline, don't stop the reset"):
                # /var/tmp is on / and anyone can write it; btrfs lets users make subvolumes there
                deep = "d=/var/tmp/deep; mkdir -p $d; for i in $(seq 70); do btrfs subvolume create $d/s >/dev/null; d=$d/s; done; touch $d/was-here"
                odd = 'n=$(printf "odd\\nroot"); mkdir -p "/var/tmp/$n" && btrfs subvolume create "/var/tmp/$n/persist" && touch "/var/tmp/$n/persist/was-here"'
                for name, cmd in [("deep", deep), ("odd", odd)]:
                    status, _ = machine.execute(f"runuser -u alice -- bash -c {shlex.quote(cmd)}")
                    print(f"MEASURED {name} subvolumes as an unprivileged user: {'allowed' if status == 0 else 'refused, made as root instead'}")
                    if status != 0:
                        machine.succeed(f"bash -c {shlex.quote(cmd)}")
                machine.succeed("touch /persist/kept-past-the-attack")
                reboot()
                machine.succeed("systemctl is-active --quiet root-reset-check.service")
                machine.fail("test -e /var/tmp/deep")
                assert machine.succeed("find /var/tmp -maxdepth 1 -name 'odd*'").strip() == "", machine.succeed("ls -lA /var/tmp")
                machine.succeed("test -e /persist/kept-past-the-attack")

            with subtest("a reboot wipes /, and keeps /persist and /var/log"):
                machine.succeed("touch /root-was-here /persist/persist-was-here /var/log/log-was-here")
                reboot()
                machine.fail("test -e /root-was-here")
                machine.succeed("test -e /persist/persist-was-here")
                machine.succeed("test -e /var/log/log-was-here")
                machine.succeed("systemctl is-active --quiet root-reset-check.service")

            with subtest("the previous boot's / stays until the next boot or a day, and doctor previous reads it"):
                # the reboot above kept the boot before it, where /root-was-here was written
                machine.succeed("test -e /run/ephemeral/previous-root")
                listed = machine.succeed("ephemeral-doctor previous").splitlines()
                assert "/root-was-here" in listed, listed
                machine.succeed("ephemeral-doctor previous copy /root-was-here /persist/recovered && test -e /persist/recovered")
                machine.fail("ephemeral-doctor previous copy /root-was-here /persist/recovered")
                machine.succeed("touch /second-boot")
                reboot()
                listed = machine.succeed("ephemeral-doctor previous").splitlines()
                assert "/second-boot" in listed and "/root-was-here" not in listed, listed
                machine.succeed("systemctl start previous-root-cleanup.service")
                top_level("test -e /mnt/btrfs/root-prev")
                # a day later, as far as the cleanup can tell: it goes by the time since boot, which
                # setting the clock doesn't change
                machine.succeed(
                    "mkdir -p /run/systemd/system/previous-root-cleanup.service.d"
                    " && printf '[Service]\\nEnvironment=MAX_AGE=0\\n' > /run/systemd/system/previous-root-cleanup.service.d/test.conf"
                    " && systemctl daemon-reload"
                )
                machine.succeed("systemctl start previous-root-cleanup.service")
                machine.succeed("rm -r /run/systemd/system/previous-root-cleanup.service.d && systemctl daemon-reload")
                top_level("test ! -e /mnt/btrfs/root-prev")
                machine.fail("test -e /run/ephemeral/previous-root")
                machine.fail("ephemeral-doctor previous")

            with subtest("a newly kept path keeps what was in it, and what's already on /persist stays"):
                # as a rebuild leaves them: empty on /persist and not mounted yet, with what was
                # written to them still on the root the reset is about to delete
                machine.succeed(
                    "umount /var/lib/carry-test /var/lib/carry-test.conf /var/lib/carry-taken"
                    " && find /persist/var/lib/carry-test -mindepth 1 -delete"
                    " && truncate -s 0 /persist/var/lib/carry-test.conf"
                    " && install -d -m 0700 -o alice -g users /var/lib/carry-test/sub"
                    " && echo carried | install -m 0640 -o alice -g users /dev/stdin /var/lib/carry-test/sub/data"
                    " && echo carried > /var/lib/carry-test.conf"
                    " && echo theirs > /persist/var/lib/carry-taken/theirs"
                    " && echo ours > /var/lib/carry-taken/ours"
                    # a copy cut off by a power loss
                    " && install -d /persist/var/lib/.carry-over/copy/sub"
                )
                reboot()
                machine.succeed("findmnt -n /var/lib/carry-test >/dev/null")
                machine.succeed("test \"$(cat /var/lib/carry-test/sub/data)\" = carried")
                machine.succeed("test \"$(stat -c '%U %G %a' /var/lib/carry-test/sub/data)\" = 'alice users 640'")
                machine.succeed("test \"$(stat -c '%U %a' /var/lib/carry-test/sub)\" = 'alice 700'")
                machine.succeed("test \"$(cat /var/lib/carry-test.conf)\" = carried")
                machine.succeed("test \"$(cat /var/lib/carry-taken/theirs)\" = theirs")
                machine.fail("test -e /var/lib/carry-taken/ours")
                machine.fail("test -e /persist/var/lib/.carry-over")
                rollback = machine.succeed("journalctl -b -u rollback -o cat")
                assert "/var/lib/carry-test is newly kept" in rollback, f"the reset didn't say so:\n{rollback}"

            with subtest("without root-blank it still boots, keeps /, and root-reset-check fails, with no marker either"):
                top_level("btrfs subvolume delete /mnt/btrfs/root-blank")
                machine.succeed("touch /root-was-here && rm /.root-reset")
                reboot()
                machine.succeed("test -e /root-was-here")
                machine.succeed("systemctl is-failed --quiet root-reset-check.service")

            with subtest("the steps ephemeral-doctor --fix-root-reset runs bring the reset back"):
                top_level(
                    "btrfs subvolume create /mnt/btrfs/blank"
                    " && btrfs subvolume snapshot -r /mnt/btrfs/blank /mnt/btrfs/root-blank"
                    " && btrfs subvolume delete /mnt/btrfs/blank"
                )
                reboot()
                machine.fail("test -e /root-was-here")
                machine.succeed("systemctl is-active --quiet root-reset-check.service")
          '';
        }).extend
          { modules = [ { globalTimeout = 900; } ]; };
    };
}
