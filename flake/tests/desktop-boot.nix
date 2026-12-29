# The boot test runs GNOME and doesn't log in; these boot each desktop and do, through the display manager's
# autologin rather than typing into the greeter. On niri and Umbriel the test checks that the shell
# comes up with the Ephemeral plugin loaded, on GNOME and Plasma that the Ephemeral app works, and on
# Plasma also that the colours follow the wallpaper.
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
      hasNoctalia = lib.elem desktop noctalia;
      picture =
        name: color:
        pkgs.runCommand "${name}.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          magick -size 640x360 "xc:${color}" "png:$out"
        '';
    in
    pkgs.testers.runNixOSTest {
      name = "desktop-boot-${desktop}";
      # it usually takes a minute, and the login a few more with software rendering
      globalTimeout = 1200;
      enableOCR = desktop != "niri";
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
          services.greetd.settings.initial_session = lib.mkIf hasNoctalia {
            user = "alice";
            command =
              {
                niri = "${config.programs.niri.package}/bin/niri-session";
                umbriel = "${config.programs.umbriel.package}/bin/start-umbriel";
              }
              .${desktop};
          };
          services.displayManager.autoLogin = lib.mkIf (!hasNoctalia) {
            enable = true;
            user = "alice";
          };
          # GDM ends the splash 10 seconds after a login. When GNOME hasn't drawn anything by then, as
          # on a slow runner, it puts its login screen in front. The boot test has the splash.
          boot.plymouth.enable = lib.mkIf (desktop == "gnome") (lib.mkForce false);
          # the default bochs-drm repaints only parts of Umbriel's screen
          virtualisation.qemu.options = lib.mkIf (desktop == "umbriel") [
            "-vga none"
            "-device virtio-gpu-pci"
          ];
          # neither GPU has 3D, so the renderer is llvmpipe, which wlroots refuses unless told
          # otherwise; real machines never need this
          systemd.user.settings.Manager.DefaultEnvironment = lib.mkIf (
            desktop == "umbriel"
          ) "WLR_RENDERER_ALLOW_SOFTWARE=1";
        };

      testScript = ''
        from datetime import timedelta
        desktop = "${desktop}"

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
        uid = machine.succeed("id -u alice").strip()
        def user(cmd):
            return f"runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/{uid} {cmd}"
        def no_user_unit_failed():
            failed = machine.succeed(user("systemctl --user --failed --no-legend --plain")).strip()
            assert failed == "", f"failed user units after login\n{failed}"
      ''
      + lib.optionalString (desktop == "plasma") ''

        with subtest("the session starts, and the colours follow the wallpaper"):
            import time
            machine.wait_until_succeeds(user("systemctl --user is-active --quiet plasma-workspace.target"), timeout=timedelta(seconds=300))
            state = "/home/alice/.local/state/ephemeral/plasma-wallpaper"
            machine.wait_until_succeeds(f"test -s {state}", timeout=timedelta(seconds=120))
            rc = "/home/alice/.config/plasma-org.kde.plasma.desktop-appletsrc"
            # Plasma saves this file many times in a row, above all at the first login
            for _ in range(12):
                machine.succeed(f"runuser -u alice -- touch {rc}")
                time.sleep(0.3)
            machine.wait_until_succeeds(user("systemctl --user is-active --quiet plasma-plasmashell.service"), timeout=timedelta(seconds=120))

            def accent():
                """the red, green and blue of the colour scheme Plasma uses now"""
                scheme = machine.succeed(user("kreadconfig6 --file kdeglobals --group General --key ColorScheme")).strip()
                assert scheme in ("Wallpaper", "Wallpaper2"), f"the colour scheme is {scheme}"
                file = f"/home/alice/.local/share/color-schemes/{scheme}.colors"
                value = machine.succeed(f"kreadconfig6 --file {file} --group Colors:Selection --key BackgroundNormal")
                used = machine.succeed(user("kreadconfig6 --file kdeglobals --group Colors:Selection --key BackgroundNormal"))
                assert used == value, f"Plasma uses {used}, and {scheme} has {value}"
                return [int(part) for part in value.split(",")]

            # picked the way the wallpaper settings do it, through Plasma itself; one has a space
            seen = []
            for source, name in [("${picture "red" "#d01010"}", "red.png"), ("${picture "blue" "#1030d0"}", "deep blue.png")]:
                machine.succeed(f"runuser -u alice -- install -D -m 644 {source} '/home/alice/Pictures/{name}'")
                # Plasma can be too busy to answer the first time; --collect forgets that try
                machine.wait_until_succeeds(
                    user(f"systemd-run --user --wait --collect --quiet plasma-apply-wallpaperimage '/home/alice/Pictures/{name}'"),
                    timeout=timedelta(seconds=60),
                )
                machine.wait_until_succeeds(f"grep -qxF '/home/alice/Pictures/{name}' {state}", timeout=timedelta(seconds=60))
                seen.append(accent())
            red, blue = seen
            print(f"the accent for a red picture is {red}, for a blue one {blue}")
            assert red[0] > red[2] and blue[2] > blue[0], "the colours aren't the pictures'"
            no_user_unit_failed()
            machine.screenshot("session")
      ''
      + lib.optionalString (desktop == "gnome") ''

        with subtest("the session starts"):
            machine.wait_until_succeeds(user("systemctl --user is-active --quiet graphical-session.target"), timeout=timedelta(seconds=300))
            no_user_unit_failed()
      ''
      + lib.optionalString (!hasNoctalia) (builtins.readFile ./_app-session.py)
      + lib.optionalString hasNoctalia ''

        with subtest("the session starts, with Noctalia and its Ephemeral plugin"):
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
            no_user_unit_failed()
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
      # niri can't draw on this VM's GPU, so only Umbriel shows the panel
      + lib.optionalString (desktop == "umbriel") ''

        with subtest("the panel opens on each tab, and reads this machine without an error"):
            display = machine.succeed(user("systemctl --user show-environment") + " | sed -n 's/^WAYLAND_DISPLAY=//p'").strip()
            # Umbriel shows its keybinds on the first login, on top of the panel, until a key is pressed
            machine.wait_for_text("Umbriel keybinds", timeout=timedelta(seconds=60))
            machine.send_key("esc")
            machine.sleep(2)
            for tab, words in [
                ("system", "Kept across reboots"),
                ("kept", "the config keeps these"),
                ("lost", "Written outside your home"),
                # this VM has no flake to list apps from, and the panel says so
                ("apps", "no flake at"),
            ]:
                toggle = user(f"env WAYLAND_DISPLAY={display} noctalia msg panel-toggle ephemeral/ephemeral:panel {tab}")
                machine.succeed(toggle)
                machine.wait_for_text(words, timeout=timedelta(seconds=60))
                machine.screenshot(f"panel-{tab}")
                machine.succeed(toggle)
                machine.sleep(1)
            errors = machine.succeed(
                "journalctl -b _SYSTEMD_USER_UNIT=noctalia.service -o cat | grep 'plugin ephemeral/ephemeral' || true"
            ).strip()
            assert errors == "", f"the panel's errors:\n{errors}"

        with subtest("an app is added and taken back through the panel, and nothing rebuilds"):
            flake = "/persist/etc/nixos"
            machine.succeed(
                f"mkdir -p {flake} && cd {flake} && echo '{{}}' >flake.nix"
                " && echo '{\"username\": \"alice\", \"desktop\": \"umbriel\"}' >settings.json"
                " && echo '[]' >apps.json && chown -R alice: ."
            )
            before = machine.succeed("readlink /run/current-system /nix/var/nix/profiles/system || true")

            def states():
                apps = json.loads(machine.succeed(user("ephemeral apps list --json")))["apps"]
                return {app["id"]: app["state"] for app in apps}

            def press(key, times):
                for _ in range(times):
                    machine.send_key(key)
                    machine.sleep(1)

            toggle = user(f"env WAYLAND_DISPLAY={display} noctalia msg panel-toggle ephemeral/ephemeral:panel apps")
            had = states()
            count = len([state for state in had.values() if state in ("add", "remove", "download")])
            machine.succeed(toggle)
            machine.wait_for_text(f"Pending .{count}.", timeout=timedelta(seconds=60))
            # past the tabs to the search, then past the filters, Refresh and Apply to the app's button
            press("tab", 6)
            machine.send_chars("keepassxc")
            # what the list says in small letters can't be read off this screen
            machine.sleep(3)
            press("tab", 6)
            machine.send_key("ret")
            machine.wait_until_succeeds(f"grep -q keepassxc {flake}/apps.json", timeout=timedelta(seconds=60))
            assert states() == {**had, "keepassxc": "add"}, f"added: {states()}"
            machine.wait_for_text(f"Pending .{count + 1}.", timeout=timedelta(seconds=60))
            machine.screenshot("panel-added")
            # opened again, it still has the search, and starts from the top
            machine.succeed(toggle)
            machine.sleep(1)
            machine.succeed(toggle)
            machine.sleep(5)
            press("tab", 12)
            machine.send_key("ret")
            machine.wait_until_fails(f"grep -q keepassxc {flake}/apps.json", timeout=timedelta(seconds=60))
            assert states() == had, f"taken back: {states()}"
            machine.wait_for_text(f"Pending .{count}.", timeout=timedelta(seconds=60))
            machine.succeed(toggle)
            machine.fail("pgrep -x nh")
            assert before == machine.succeed("readlink /run/current-system /nix/var/nix/profiles/system || true"), "something rebuilt"
            machine.succeed(f"rm -r {flake}")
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
      checks = lib.genAttrs' [ "gnome" "plasma" "niri" "umbriel" ] (
        desktop: lib.nameValuePair "desktop-boot-${desktop}" (test pkgs desktop)
      );
    };
}
