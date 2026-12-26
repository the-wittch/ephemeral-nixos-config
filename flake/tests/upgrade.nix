{ config, lib, ... }:
let
  # Where the upgrade tests start: the release before this one, and the first of the current major
  # version, since `ephemeral update` moves a machine straight to the newest release however many
  # it skips. previous.json moves with every release; major.json is moved by hand at a new major.
  pins = {
    "" = lib.importJSON ../../tests/upgrade/previous.json;
    "-major" = lib.importJSON ../../tests/upgrade/major.json;
  };

  settings = {
    hostname = "upgrade";
    username = "alice";
    diskDevice = "/dev/vda";
    swapSize = "1G";
    desktop = "gnome";
  };

  machine =
    nixos:
    { lib, ... }:
    {
      imports = [
        nixos.vm
        nixos.pc
        nixos.full
        nixos.opensnitch
        nixos.gnome
        # releases before this change switch the dotfiles on with their own module
        (nixos.dotfiles or { })
      ];
      ephemeral.settings = settings;
      boot.consoleLogLevel = lib.mkForce 7;
      # test machines leave switch-to-configuration out unless asked
      system.switch.enable = true;
      # the test driver's shell, which runs the switch; a newer nixpkgs changes its unit, and
      # restarting it would cut the switch off halfway
      systemd.services.backdoor.restartIfChanged = false;
    };
in
{
  perSystem =
    { pkgs, system, ... }:
    let
      # built only for its system; never run
      next =
        (pkgs.testers.runNixOSTest {
          name = "upgrade-next";
          node.pkgsReadOnly = false;
          nodes.machine = machine config.ephemeral.aspects.nixos;
          testScript = "";
        }).nodes.machine.system.build.toplevel;

      tests =
        suffix: pin:
        let
          previous = builtins.getFlake "git+https://github.com/the-wittch/ephemeral-nixos-config?rev=${pin.rev}";
          # keyed as its own modules import them, so one they all import is applied once
          previousAspects = import ../../modules/_keyed.nix lib "nixos" previous.modules.nixos;
          # the previous release as a test VM, to start from this test's script
          previousVm =
            (previous.inputs.nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
              name = "upgrade-previous${suffix}";
              node.pkgsReadOnly = false;
              nodes.machine = machine previousAspects;
              testScript = "";
            }).nodes.machine.system.build.vm;
        in
        {
          # switching skips what only happens at boot, so this boots this code on the /persist the
          # previous release left
          "upgrade-boot${suffix}" = pkgs.testers.runNixOSTest {
            name = "upgrade-boot${suffix}";
            # it usually takes under 2 minutes
            globalTimeout = 600;
            node.pkgsReadOnly = false;
            nodes.machine = machine config.ephemeral.aspects.nixos;

            testScript = ''
              from datetime import timedelta

              def is_clean(vm, stage):
                  vm.wait_for_unit("multi-user.target")
                  vm.wait_until_succeeds("systemctl is-system-running --wait | grep -qxE 'running|degraded'", timeout=timedelta(seconds=180))
                  failed = vm.succeed("systemctl --failed --no-legend --plain").strip()
                  assert failed == "", f"{stage}: failed units\n{failed}"
                  for unit in ["display-manager.service", "home-manager-alice.service"]:
                      vm.succeed(f"systemctl is-active --quiet {unit}")
                  print(f"ok: {stage} is clean")

              old = create_machine("${previousVm}/bin/run-${settings.hostname}-vm", name="old")
              old.start()
              is_clean(old, "${pin.tag}")
              old.succeed(
                  "echo kept > /persist/upgrade-marker"
                  " && runuser -u alice -- sh -c 'echo kept > ~/upgrade-marker'"
                  " && echo old-secret | systemd-creds encrypt --with-key=host --name=t - /persist/t.cred"
              )
              machine_id = old.succeed("cat /etc/machine-id").strip()
              old.shutdown()

              with subtest("this code boots on the /persist ${pin.tag} wrote"):
                  machine.state_dir = old.state_dir
                  machine.start()
                  is_clean(machine, "this code")
                  machine.succeed("grep -qx kept /persist/upgrade-marker")
                  machine.succeed("grep -qx kept /home/alice/upgrade-marker")
                  assert machine.succeed("cat /etc/machine-id").strip() == machine_id, "the machine id changed"
                  got = machine.succeed("systemd-creds decrypt --name=t /persist/t.cred -").strip()
                  assert got == "old-secret", f"a credential from ${pin.tag} no longer decrypts: {got!r}"
                  machine.succeed("echo new > /persist/newer-marker")
                  machine.shutdown()

              with subtest("${pin.tag} boots again on what this code wrote, as from the boot menu"):
                  old.start()
                  is_clean(old, "${pin.tag} again")
                  old.succeed("grep -qx new /persist/newer-marker && grep -qx kept /home/alice/upgrade-marker")
                  assert old.succeed("cat /etc/machine-id").strip() == machine_id, "the machine id changed"
                  # the driver only stops the test's own nodes, and waits for this one
                  old.shutdown()
            '';
          };

          "upgrade${suffix}" = previous.inputs.nixpkgs.legacyPackages.${system}.testers.runNixOSTest {
            name = "upgrade${suffix}";
            # it usually takes a minute
            globalTimeout = 600;
            node.pkgsReadOnly = false;

            nodes.machine = {
              imports = [ (machine previousAspects) ];
              virtualisation.additionalPaths = [ next ];
            };

            testScript = ''
              from datetime import timedelta

              def is_clean(stage):
                  machine.wait_until_succeeds("systemctl is-system-running --wait | grep -qxE 'running|degraded'", timeout=timedelta(seconds=180))
                  failed = machine.succeed("systemctl --failed --no-legend --plain").strip()
                  assert failed == "", f"{stage}: failed units\n{failed}"
                  for unit in ["display-manager.service", "home-manager-alice.service"]:
                      machine.succeed(f"systemctl is-active --quiet {unit}")
                  print(f"ok: {stage} is clean")

              machine.wait_for_unit("multi-user.target")
              is_clean("${pin.tag}")
              machine.succeed("echo kept > /persist/upgrade-marker && runuser -u alice -- sh -c 'echo kept > ~/upgrade-marker'")

              with subtest("switch from ${pin.tag} to this code"):
                  # "test" skips the bootloader; the VM has no boot disk to install one on
                  machine.succeed("${next}/bin/switch-to-configuration test >&2")
                  assert machine.succeed("readlink -f /run/current-system").strip() == "${next}"
                  is_clean("after the switch")
                  machine.succeed("grep -qx kept /persist/upgrade-marker")
                  machine.succeed("grep -qx kept /home/alice/upgrade-marker")

              with subtest("switch back to ${pin.tag}, as ephemeral update --previous does"):
                  machine.succeed("/run/booted-system/bin/switch-to-configuration test >&2")
                  assert machine.succeed("readlink -f /run/current-system").strip() == machine.succeed("readlink -f /run/booted-system").strip()
                  is_clean("after switching back")
                  machine.succeed("grep -qx kept /persist/upgrade-marker")
                  machine.succeed("grep -qx kept /home/alice/upgrade-marker")
            '';
          };
        };
    in
    {
      checks = lib.concatMapAttrs tests pins;
    };
}
