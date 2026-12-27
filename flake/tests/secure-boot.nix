# A machine on the previous release turns secureBoot on after updating, as docs/security.md
# describes, on firmware that starts in Setup Mode and keeps its variables across reboots.
{ config, lib, ... }:
let
  pin = lib.importJSON ../../tests/upgrade/previous.json;
  previous = builtins.getFlake "git+https://github.com/the-wittch/ephemeral-nixos-config?rev=${pin.rev}";
  # keyed as its own modules import them, so one they all import is applied once
  previousAspects = import ../../modules/_keyed.nix lib "nixos" previous.modules.nixos;

  # from either release's aspects, on a real ESP; vm.nix boots the kernel directly with no disk
  machine =
    nixos:
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        nixos.vm
        nixos.base
      ];
      ephemeral.settings = {
        hostname = "secureboot";
        username = "alice";
        diskDevice = "/dev/vda";
        swapSize = "1G";
      };
      boot.consoleLogLevel = lib.mkForce 7;
      boot.loader.limine.enable = lib.mkOverride 10 true;
      system.switch.enable = true;
      environment.systemPackages = [
        pkgs.efibootmgr
        pkgs.sbsigntool
      ];
      virtualisation = {
        useBootLoader = true;
        useEFIBoot = true;
        diskImage = lib.mkOverride 10 "./${config.system.name}.qcow2";
      };
    };
in
{
  perSystem =
    { pkgs, system, ... }:
    let
      nixos = config.ephemeral.aspects.nixos;
      build =
        name: modules:
        (pkgs.testers.runNixOSTest {
          inherit name;
          node.pkgsReadOnly = false;
          nodes.machine.imports = [ (machine nixos) ] ++ modules;
          testScript = "";
        }).nodes.machine.system.build.toplevel;
      next = build "secure-boot-next" [ ];
      signed = build "secure-boot-signed" [ nixos.secure-boot ];
      # as a failed enroll-config leaves it: nixpkgs' install goes on, and signs Limine without the
      # menu's checksum in it
      unenrolled = build "secure-boot-unenrolled" [
        nixos.secure-boot
        (
          { lib, ... }:
          {
            boot.loader.limine.enrollConfig = lib.mkForce false;
            # nixpkgs refuses that with Secure Boot on
            assertions = lib.mkForce [ ];
          }
        )
      ];
    in
    {
      checks.secure-boot = previous.inputs.nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
        name = "secure-boot";
        # it usually takes 4 minutes
        globalTimeout = 900;
        node.pkgsReadOnly = false;

        nodes.machine = {
          imports = [ (machine previousAspects) ];
          virtualisation.additionalPaths = [
            next
            signed
            unenrolled
          ];
        };

        testScript = ''
          import datetime
          import re
          import shutil

          db = "/var/lib/sbctl/keys/db"
          limine = "/boot/EFI/limine/BOOTX64.EFI /boot/EFI/BOOT/BOOTX64.EFI"
          # the kernel or systemd writing to the serial console: Limine has started a kernel
          kernel_started = r"Linux version|systemd\[1\]"

          def efivar(name):
              path = f"/sys/firmware/efi/efivars/{name}-8be4df61-93ca-11d2-aa0d-00e098032b8c"
              return int(machine.succeed(f"od -An -tu1 -j4 -N1 {path}").strip())

          def booted():
              return machine.succeed("readlink -f /run/booted-system").strip()

          def install(system):
              machine.succeed(
                  f"nix-env -p /nix/var/nix/profiles/system --set {system}"
                  f" && {system}/bin/switch-to-configuration boot >&2"
              )

          def reboot():
              machine.shutdown()
              machine.start()
              machine.wait_for_unit("multi-user.target")

          def signed_with_this_key():
              machine.succeed(f"for efi in {limine}; do sbverify --cert {db}/db.pem $efi; done")

          machine.start()
          machine.wait_for_unit("multi-user.target")

          with subtest("${pin.tag} boots from Limine, with the firmware in Setup Mode"):
              assert efivar("SecureBoot") == 0, "Secure Boot is already on"
              assert efivar("SetupMode") == 1, "the firmware isn't in Setup Mode"

          with subtest("after the update, /var/lib/sbctl is kept on /persist"):
              install("${next}")
              reboot()
              assert booted() == "${next}", f"booted {booted()}"
              machine.succeed("mountpoint -q /var/lib/sbctl")

          with subtest("turning secureBoot on makes keys on /persist, signs Limine and enrolls the keys"):
              install("${signed}")
              machine.succeed(f"test -s /persist{db}/db.key")
              signed_with_this_key()
              assert efivar("SetupMode") == 0, "the keys weren't enrolled"
              key = machine.succeed(f"sha256sum < {db}/db.key")

          with subtest("the machine boots with Secure Boot on"):
              reboot()
              assert booted() == "${signed}", f"booted {booted()}"
              assert efivar("SecureBoot") == 1, "Secure Boot is off"

          with subtest("fwupd's EFI program is signed with this machine's key, and fwupd doesn't look for shim"):
              machine.wait_for_unit("fwupd-efi-sign.service")
              machine.succeed(f"sbverify --cert {db}/db.pem /run/fwupd-efi/fwupdx64.efi.signed")
              machine.succeed("grep -qx 'DisableShimForSecureBoot=true' /etc/fwupd/fwupd.conf")

          with subtest("a rebuild signs again with the same key"):
              machine.succeed("${signed}/bin/switch-to-configuration boot >&2")
              signed_with_this_key()
              assert machine.succeed(f"sha256sum < {db}/db.key") == key, "the key changed"

          with subtest("a rebuild fails when the menu's checksum didn't go into Limine"):
              out = machine.fail("${unenrolled}/bin/switch-to-configuration boot 2>&1")
              assert "doesn't have the boot menu's checksum" in out, out
              machine.succeed("${signed}/bin/switch-to-configuration boot >&2")
              signed_with_this_key()

          with subtest("with /var/lib/sbctl not mounted, as in a chroot, a rebuild still uses the key on /persist"):
              machine.succeed("umount /var/lib/sbctl")
              machine.succeed("${signed}/bin/switch-to-configuration boot >&2")
              machine.succeed(f"for efi in {limine}; do sbverify --cert /persist{db}/db.pem $efi; done")
              assert machine.succeed(f"sha256sum < /persist{db}/db.key") == key, "new keys were made"

          with subtest("with every firmware entry gone, the signed fallback copy starts the machine"):
              out = machine.succeed("efibootmgr")
              for num in re.findall(r"^Boot([0-9A-F]{4})[* ]", out, re.M):
                  machine.succeed(f"efibootmgr -q -B -b {num}")
              machine.shutdown()
              machine.start()
              # seen on a boot that works, so its absence below means something
              machine.wait_for_console_text(kernel_started, timeout=datetime.timedelta(minutes=2))
              machine.wait_for_unit("multi-user.target")
              assert booted() == "${signed}", f"booted {booted()}"
              assert efivar("SecureBoot") == 1, "Secure Boot is off"

          def refused(what):
              machine.shutdown()
              machine.start()
              try:
                  machine.wait_for_console_text(kernel_started, timeout=datetime.timedelta(minutes=2))
                  started = True
              except Exception:
                  started = False
              assert not started, f"{what} was started"
              machine.crash()

          # neither of these boots again, so the second gets the disk as it was before the first
          machine.shutdown()
          disk = next(machine.state_dir.glob("*.qcow2"))
          shutil.copy(disk, f"{disk}.good")
          machine.start()
          machine.wait_for_unit("multi-user.target")

          with subtest("Limine refuses to start a kernel that was changed"):
              machine.succeed('for f in /boot/limine/kernels/*; do printf x >> "$f"; done')
              refused("a changed kernel")

          # the menu has the kernel's command line and the kernels' checksums
          with subtest("Limine refuses a menu that was changed"):
              shutil.move(f"{disk}.good", disk)
              machine.start()
              machine.wait_for_unit("multi-user.target")
              machine.succeed("echo '# changed' >> /boot/limine/limine.conf")
              refused("a changed menu")
        '';
      };
    };
}
