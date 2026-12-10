{ config, ... }:
let
  hm = config.ephemeral.aspects.homeManager;
  nixos = config.ephemeral.aspects.nixos;
in
{
  flake.modules.nixos.noctalia-base =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      greeter = config.services.greetd.settings.default_session.user;
      luciole = pkgs.callPackage ./_luciole.nix { };
    in
    {
      imports = [ nixos.graphical ];

      programs.noctalia = {
        enable = true;
        systemd.enable = true;
        recommendedServices.enable = true;
      };
      services.displayManager.noctalia-greeter.enable = true;
      # the greeter writes its state there, as the module's own tmpfiles rule sets it up
      preservation.preserveAt."/persist".directories = [
        {
          directory = "/var/lib/noctalia-greeter";
          user = greeter;
          group = config.users.users.${greeter}.group;
          mode = "0750";
        }
      ];

      services.gnome.gnome-keyring.enable = true;
      # the greeter logs in through greetd
      security.pam.services.greetd.enableGnomeKeyring = true;
      # Chromium and Electron only look for the keyring on desktops they know by name, and niri and
      # Umbriel aren't among them: VS Code asks to store secrets with a key anyone can read, and
      # Brave does it without asking. Signal no longer takes commandLineArgs, and Element would be
      # rebuilt from source with them, so those two get a wrapper around the program instead; their
      # menu entries run it by name, so they get the wrapper too.
      nixpkgs.overlays = [
        (
          _: prev:
          lib.genAttrs [ "vscode" "brave" "brave-origin" "chromium" "obsidian" ] (
            name: prev.${name}.override { commandLineArgs = "--password-store=gnome-libsecret"; }
          )
          // lib.genAttrs [ "signal-desktop" "element-desktop" ] (
            name:
            prev.symlinkJoin {
              name = "${name}-${prev.${name}.version}";
              inherit (prev.${name}) version meta passthru;
              paths = [ prev.${name} ];
              nativeBuildInputs = [ prev.makeWrapper ];
              postBuild = ''
                rm $out/bin/${name}
                makeWrapper ${prev.${name}}/bin/${name} $out/bin/${name} \
                  --add-flags --password-store=gnome-libsecret
              '';
            }
          )
        )
      ];

      # the screen reader, which GNOME and Plasma turn on themselves; niri starts it with Super+Alt+S
      services.orca.enable = true;

      # gvfs gives Luciole the trash, network shares and phones
      services.gvfs.enable = true;

      # Luciole is the Open and Save dialog too; the desktop's own portals keep the rest
      xdg.portal.extraPortals = [ luciole ];

      # the apps GNOME comes with, so files in Luciole open in something
      environment.systemPackages = with pkgs; [
        luciole
        brightnessctl
        playerctl
        loupe
        papers
        gnome-text-editor
        file-roller
        gnome-calculator
        gst-thumbnailers
      ];

      # VS Code and browsers claim folders, text and images too, and with no default either could open them
      xdg.mime.defaultApplications =
        lib.genAttrs [ "image/png" "image/jpeg" "image/gif" "image/webp" "image/avif" "image/svg+xml" ] (
          _: "org.gnome.Loupe.desktop"
        )
        // lib.genAttrs [
          "application/zip"
          "application/x-tar"
          "application/x-compressed-tar"
          "application/x-7z-compressed"
        ] (_: "org.gnome.FileRoller.desktop")
        // {
          "inode/directory" = "dev.noctalia.luciole.desktop";
          "application/pdf" = "org.gnome.Papers.desktop";
          "text/plain" = "org.gnome.TextEditor.desktop";
        };
    };

  flake.modules.nixos.noctalia = {
    imports = [
      nixos.noctalia-base
      nixos.home-manager
    ];

    # set here, since syncing it from the shell runs a root helper
    services.displayManager.noctalia-greeter.settings.appearance.theme_mode = "dark";

    home-manager.sharedModules = [ hm.noctalia ];
  };

  flake.modules.homeManager.noctalia =
    { pkgs, ... }:
    let
      # The wallpaper's snowflake for the bar, in white for Noctalia to tint in the bar's colour:
      # two bands knocked sideways and a few pixels breaking off its right side, as on the
      # wallpaper. They're big enough to still show at bar size, about 22 pixels across.
      snowflake = pkgs.runCommand "ephemeral-snowflake.png" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
        {
          echo '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="128" height="128" viewBox="127.3 -1005.8 580 580">'
          echo '<defs><g id="f">'
          sed -n '/^<g transform="translate(1920 900)/,/^<\/g><\/g>/{/^<path /p}' ${../../assets/wallpaper.svg} |
            sed -E 's/ fill="[^"]*"/ fill="#fff"/; s/ (fill-opacity|opacity|filter|stroke|stroke-width|stroke-linejoin)="[^"]*"//g'
          cat <<'EOF'
        </g>
        <clipPath id="rest"><path d="M 0 -1100 H 800 V -812 H 0 Z M 0 -778 H 800 V -626 H 0 Z M 0 -600 H 800 V -300 H 0 Z"/></clipPath>
        <clipPath id="band1"><rect x="0" y="-812" width="800" height="34"/></clipPath>
        <clipPath id="band2"><rect x="0" y="-626" width="800" height="26"/></clipPath>
        </defs>
        <use xlink:href="#f" clip-path="url(#rest)"/>
        <g clip-path="url(#band1)"><use xlink:href="#f" transform="translate(34 0)"/></g>
        <g clip-path="url(#band2)"><use xlink:href="#f" transform="translate(-30 0)"/></g>
        <rect x="648" y="-738" width="34" height="34" fill="#fff" opacity="0.9"/>
        <rect x="666" y="-682" width="24" height="24" fill="#fff" opacity="0.6"/>
        <rect x="622" y="-790" width="20" height="20" fill="#fff" opacity="0.45"/>
        </svg>
        EOF
        } >snowflake.svg
        [ "$(grep -c 'transform="rotate(' snowflake.svg)" = 6 ] || { echo "the snowflake's six paths weren't found in wallpaper.svg" >&2; exit 1; }
        rsvg-convert -w 128 -h 128 snowflake.svg -o $out
      '';

      # Noctalia reads a path source as a folder of plugins, so the plugin sits one level down
      plugin = pkgs.runCommand "noctalia-plugin-ephemeral" { nativeBuildInputs = [ pkgs.noctalia ]; } ''
        mkdir -p $out
        cp -r ${./noctalia-plugin} $out/ephemeral
        HOME=$TMPDIR noctalia plugins lint $out
      '';

      # Luciole's Scripts menu passes the selection as arguments, or nothing from a folder's
      # background, which then means that folder. The restore needs sudo and asks which snapshot,
      # so it runs in a terminal, one path after another.
      restoreScript = pkgs.writeShellScript "restore-from-a-snapshot" ''
        if [[ ''${1-} != --in-terminal ]]; then
          exec "''${TERMINAL:-ghostty}" -e "$0" --in-terminal "$@"
        fi
        shift
        (($#)) || set -- "$PWD"
        for path; do
          ephemeral snapshot restore "$path"
          echo
        done
        read -rp "Press Enter to close."
      '';
    in
    {
      # named for the menu, which shows the file name
      xdg.dataFile."luciole/scripts/Restore from a snapshot".source = restoreScript;

      programs.noctalia = {
        enable = true;
        settings = {
          theme = {
            mode = "dark";
            shell_mode = "dark";
            # Luciole's colours.toml, written from the shell's palette and again whenever it changes
            templates = {
              enable_builtin_templates = true;
              builtin_ids = [ "luciole" ];
            };
          };
          widget.control-center = {
            custom_image = "${snowflake}";
            custom_image_colorize = true;
          };
          plugins = {
            enabled = [ "ephemeral/ephemeral" ];
            source = [
              {
                name = "ephemeral";
                kind = "path";
                location = "${plugin}";
                enabled = true;
              }
            ];
          };
          widget.ephemeral.type = "ephemeral/ephemeral:status";
          # Noctalia's own list with the ghost before the control centre; the other lanes keep their defaults
          bar.default.end = [
            "media"
            "tray"
            "notifications"
            "clipboard"
            "network"
            "bluetooth"
            "volume"
            "brightness"
            "battery"
            "ephemeral"
            "control-center"
            "session"
          ];
          shell.greeter_sync.auto_sync = false;
          # Noctalia's idle lock is off by default; Plasma and GNOME lock after a few idle minutes
          lockscreen = {
            enabled = true;
            lock_before_suspend = true;
          };
          idle.behavior.lock = {
            enabled = true;
            action = "lock";
            timeout = 600;
          };
        };
      };
    };
}
