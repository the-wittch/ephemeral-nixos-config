{ config, ... }:
let
  nixos = config.ephemeral.aspects.nixos;

  niri =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      package = config.programs.niri.package;
      # the accent, in place of the compositor's blue
      accent = (lib.importJSON ../branding/tokens.json).terminal.brandPrimary.dark;

      # only that file, so the system doesn't keep the rest of niri's source
      defaults = pkgs.runCommand "niri-default-config.kdl" { } ''
        cp ${package.src}/resources/default-config.kdl $out
      '';

      dissolve = builtins.readFile ./dissolve/core.glsl + builtins.readFile ./dissolve/niri.glsl;

      # binds in a later file replace the same keys before it; Super+Alt+L started swaylock, which
      # isn't installed. An animation's whole subsection is replaced too, so an empty
      # window-open {} in local.kdl brings back niri's own.
      niriConfig = pkgs.writeText "niri-config.kdl" ''
        include "${defaults}"

        binds {
            // niri's own starts Alacritty
            Mod+T hotkey-overlay-title="Open a Terminal" { spawn "ghostty"; }
            Super+Alt+L hotkey-overlay-title="Lock the Screen" { spawn "noctalia" "msg" "session" "lock"; }
        }

        // niri opens windows at half the screen; full width, as on Umbriel, and Mod+R still
        // cycles through the narrower presets
        layout {
            default-column-width { proportion 1.0; }
            focus-ring { active-color "${accent}"; }
        }

        animations {
            window-open {
                duration-ms 220
                curve "ease-out-cubic"
                custom-shader r"
        ${dissolve}
                "
            }
            window-close {
                duration-ms 200
                curve "ease-out-quad"
                custom-shader r"
        ${dissolve}
                "
            }
        }

        include optional=true "~/.config/niri/local.kdl"
      '';
    in
    {
      programs.niri.enable = true;
      # niri's own choice is GNOME's dialog, which needs Nautilus; Umbriel's portal prefers Luciole itself
      xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = [
        "luciole"
        "gtk"
      ];
      environment.systemPackages = with pkgs; [
        xwayland-satellite
        fuzzel
      ];

      # niri reads this only while ~/.config/niri/config.kdl doesn't exist; your own changes go
      # in ~/.config/niri/local.kdl
      environment.etc."niri/config.kdl".source =
        pkgs.runCommand "niri-config.kdl" { nativeBuildInputs = [ package ]; }
          ''
            HOME=$TMPDIR niri validate -c ${niriConfig}
            cp ${niriConfig} $out
          '';
    };
in
{
  flake.modules.nixos.niri.imports = [
    niri
    nixos.noctalia
  ];

  flake.modules.nixos."minimal-niri".imports = [
    niri
    nixos.noctalia-base
  ];
}
