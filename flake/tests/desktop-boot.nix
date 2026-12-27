# The boot test runs GNOME; these boot the other desktops far enough to show their login screen.
# On niri and Umbriel the test also logs in, through greetd's autologin rather than typing into
# the greeter, and checks that the shell comes up with the Ephemeral plugin loaded.
{ config, lib, ... }:
let
  nixos = config.ephemeral.aspects.nixos;
  noctalia = [
    "niri"
    "umbriel"
  ];
  test =
    pkgs: desktop:
    let
      logsIn = lib.elem desktop noctalia;
    in
    pkgs.testers.runNixOSTest {
      name = "desktop-boot-${desktop}";
      # it usually takes a minute, and the login a few more with software rendering
      globalTimeout = if logsIn then 1200 else 600;
      node.pkgsReadOnly = false;

      nodes.machine =
        { config, lib, ... }:
        {
          imports = [
            nixos.vm
            nixos.pc
            nixos.full
            nixos.opensnitch
            nixos.${desktop}
          ];
          ephemeral.settings = {
            hostname = "desktoptest";
            username = "alice";
            diskDevice = "/dev/vda";
            swapSize = "1G";
            inherit desktop;
          };
          boot.consoleLogLevel = lib.mkForce 7;
          # what the greeter starts for each session, as their wayland-sessions entries say
          services.greetd.settings.initial_session = lib.mkIf logsIn {
            user = "alice";
            command =
              {
                niri = "${config.programs.niri.package}/bin/niri-session";
                umbriel = "${config.programs.umbriel.package}/bin/start-umbriel";
              }
              .${desktop};
          };
          # the VM's only GPU is bochs-drm, so the renderer is llvmpipe, which wlroots refuses
          # unless told otherwise; real machines never need this
          systemd.user.settings.Manager.DefaultEnvironment = lib.mkIf (
            desktop == "umbriel"
          ) "WLR_RENDERER_ALLOW_SOFTWARE=1";
        };

      testScript = ''
        from datetime import timedelta

        def boot_is_clean(boot):
            machine.wait_for_unit("multi-user.target")
            machine.wait_until_succeeds("systemctl is-system-running --wait | grep -qxE 'running|degraded'", timeout=timedelta(seconds=180))
            cycles = machine.succeed("journalctl -b --no-pager -o cat | grep -i 'ordering cycle' || true").strip()
            assert cycles == "", f"boot {boot}: ordering cycle\n{cycles}"
            failed = machine.succeed("systemctl --failed --no-legend --plain").strip()
            assert failed == "", f"boot {boot}: failed units\n{failed}"
            for unit in ["display-manager.service", "home-manager-alice.service"]:
                machine.succeed(f"systemctl is-active --quiet {unit}")
            print(f"ok: boot {boot} is clean")

        boot_is_clean(1)
      ''
      + lib.optionalString logsIn ''

        with subtest("the session starts, with Noctalia and its Ephemeral plugin"):
            uid = machine.succeed("id -u alice").strip()
            def user(cmd):
                return f"runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/{uid} {cmd}"
            machine.wait_until_succeeds(user("systemctl --user is-active --quiet graphical-session.target"), timeout=timedelta(seconds=300))
            machine.wait_until_succeeds(user("systemctl --user is-active --quiet noctalia.service"), timeout=timedelta(seconds=120))
            # Noctalia skips a plugin it can't load with a line in its log and nothing in the bar
            machine.wait_until_succeeds(
                "journalctl -b _SYSTEMD_USER_UNIT=noctalia.service -o cat | grep -qF \"loaded plugin 'ephemeral/ephemeral'\"",
                timeout=timedelta(seconds=120),
            )
            # without one, pkexec can't ask for a password
            machine.wait_until_succeeds(
                "journalctl -b _SYSTEMD_USER_UNIT=noctalia.service -o cat | grep -qF 'registered Polkit authentication agent'",
                timeout=timedelta(seconds=60),
            )
            failed = machine.succeed(user("systemctl --user --failed --no-legend --plain")).strip()
            assert failed == "", f"failed user units after login\n{failed}"
            machine.screenshot("session")

        with subtest("the dates of the snapshots, which the panel reads as alice"):
            import json
            machine.succeed("systemctl start snapper-timeline.service")
            # the timeline service returns before the snapshot exists
            machine.wait_until_succeeds("snapper -c persist --csvout list --columns number | tail -n 1 | grep -qvx 0", timeout=timedelta(seconds=30))
            machine.succeed("systemctl start snapshot-dates.service")
            dates = json.loads(machine.succeed("runuser -u alice -- cat /run/ephemeral-snapshots/snapshots.json"))
            assert dates["count"] >= 1 and dates["last"] > dates["booted"] > 0, f"snapshot dates: {dates}"
      ''
      + ''

        with subtest("root is wiped, /persist is kept"):
            machine.succeed("touch /root-was-here /persist/persist-was-here")
            machine.shutdown()
            machine.start()
            boot_is_clean(2)
            machine.fail("test -e /root-was-here")
            machine.succeed("test -e /persist/persist-was-here")
      '';
    };
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks = lib.genAttrs' [ "plasma" "niri" "umbriel" ] (
        desktop: lib.nameValuePair "desktop-boot-${desktop}" (test pkgs desktop)
      );
    };
}
