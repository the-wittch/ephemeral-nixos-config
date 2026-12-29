{ config, ... }:
let
  hm = config.ephemeral.aspects.homeManager;
  nixos = config.ephemeral.aspects.nixos;
in
{
  # in base, so a module for every desktop can set it
  flake.modules.nixos.base =
    { lib, ... }:
    {
      options.ephemeral.noctalia.excludePackages = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [ ];
        example = lib.literalExpression "[ pkgs.papers ]";
        description = "Apps niri and Umbriel come with to leave out: loupe, papers, gnome-text-editor, file-roller or gnome-calculator.";
      };
    };

  flake.modules.nixos.noctalia-base =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      apps = utils.removePackagesByName (with pkgs; [
        loupe
        papers
        gnome-text-editor
        file-roller
        gnome-calculator
      ]) config.ephemeral.noctalia.excludePackages;
      # nothing opens in an app that's left out
      opens =
        app: desktop: types:
        lib.optionalAttrs (lib.elem (lib.getName app) (map lib.getName apps)) (
          lib.genAttrs types (_: desktop)
        );
      greeter = config.services.greetd.settings.default_session.user;
      # nixpkgs' own as soon as it has one, which its cache has built
      luciole = pkgs.luciole or (pkgs.callPackage ./_luciole.nix { });
    in
    {
      imports = [ nixos.graphical ];

      programs.noctalia = {
        enable = true;
        systemd.enable = true;
        recommendedServices.enable = true;
      };
      services.displayManager.noctalia-greeter.enable = true;

      # Off by default, and niri and Umbriel have no other agent, so GParted and other pkexec apps
      # failed with "No authentication agent found". Noctalia reads this before your own settings, on
      # the small install too, which has no Home Manager to write them.
      environment.etc."xdg/noctalia/ephemeral.toml".source =
        (pkgs.formats.toml { }).generate "noctalia-ephemeral.toml"
          { shell.polkit_agent = true; };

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
      environment.systemPackages =
        apps
        ++ (with pkgs; [
          luciole
          brightnessctl
          playerctl
          gst-thumbnailers
          # the icons GTK apps expect to find; GNOME has it anyway
          adwaita-icon-theme
        ]);

      # VS Code and browsers claim folders, text and images too, and with no default either could open them
      xdg.mime.defaultApplications =
        opens pkgs.loupe "org.gnome.Loupe.desktop" [
          "image/png"
          "image/jpeg"
          "image/gif"
          "image/webp"
          "image/avif"
          "image/svg+xml"
        ]
        // opens pkgs.file-roller "org.gnome.FileRoller.desktop" [
          "application/zip"
          "application/x-tar"
          "application/x-compressed-tar"
          "application/x-7z-compressed"
        ]
        // opens pkgs.papers "org.gnome.Papers.desktop" [ "application/pdf" ]
        // opens pkgs.gnome-text-editor "org.gnome.TextEditor.desktop" [ "text/plain" ]
        // {
          "inode/directory" = "dev.noctalia.luciole.desktop";
        };
    };

  flake.modules.nixos.noctalia = {
    imports = [
      nixos.noctalia-base
      nixos.home-manager
      nixos.snapshot-dates
    ];

    # set here, since syncing it from the shell runs a root helper
    services.displayManager.noctalia-greeter.settings.appearance.theme_mode = "dark";

    home-manager.sharedModules = [ hm.noctalia ];
  };

  flake.modules.homeManager.noctalia =
    { lib, pkgs, ... }:
    let
      # A plugin's image isn't tinted the way the bar's glyphs are, so the bar's snowflake is drawn
      # in the bar's text colour, and the panel's in the accent.
      tokens = lib.importJSON ../branding/tokens.json;
      snowflake =
        name: fill:
        pkgs.runCommand "ephemeral-${name}.png" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
          rsvg-convert -w 128 -h 128 ${
            import ../branding/_snowflake.nix {
              inherit pkgs fill;
              small = true;
            }
          } -o $out
        '';

      # Noctalia reads a path source as a folder of plugins, so the plugin sits one level down
      plugin = pkgs.runCommand "noctalia-plugin-ephemeral" { nativeBuildInputs = [ pkgs.noctalia ]; } ''
        mkdir -p $out
        cp -r ${./noctalia-plugin} $out/ephemeral
        # what came from the store is read-only
        chmod u+w $out/ephemeral
        cp ${snowflake "bar" tokens.surfaces.text.dark} $out/ephemeral/snowflake-bar.png
        cp ${snowflake "panel" tokens.terminal.brandPrimary.dark} $out/ephemeral/snowflake-panel.png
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
          # Noctalia's own list with the snowflake before the control centre; the other lanes keep their defaults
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
