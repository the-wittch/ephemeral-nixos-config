{ config, ... }:
let
  nixos = config.ephemeral.aspects.nixos;

  umbriel =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      settings = config.ephemeral.settings;
      package = config.programs.umbriel.package;
      # the accent, in place of the compositor's blue
      accent = (lib.importJSON ../branding/tokens.json).terminal.brandPrimary.dark;

      # Umbriel's own show_cheatsheet opens it at every start; this opens it at the first login only
      cheatsheetOnce = pkgs.writeShellScript "umbriel-cheatsheet-once" ''
        marker=''${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/umbriel-cheatsheet-shown
        [ -e "$marker" ] && exit 0
        ${package}/bin/umbriel msg cheatsheet-open || exit 0
        mkdir -p "''${marker%/*}" && touch "$marker"
      '';

      dissolve = pkgs.writeText "ephemeral-dissolve.glsl" (
        builtins.readFile ./dissolve/core.glsl + builtins.readFile ./dissolve/umbriel.glsl
      );

      # The file that includes others is applied after them, so ours is an include too, ahead of
      # local.toml in the same list; that keeps local.toml last. It's always there, so optional
      # only for the order. effect = "" in local.toml brings back Umbriel's own animations.
      ephemeralConfig = pkgs.writeText "umbriel-ephemeral.toml" ''
        [effects.preset."ephemeral-dissolve"]
        kind = "animation"
        shader = "${dissolve}"

        [animation.windows_in]
        effect = "ephemeral-dissolve"
        duration_ms = 220
        curve = "easeout"

        [animation.windows_out]
        effect = "ephemeral-dissolve"
        duration_ms = 200
        curve = "easeout"

        [general]
        show_cheatsheet = false
        autostart = ["${cheatsheetOnce}"]

        [colors]
        accent_primary = "${accent}"

        [colors.border]
        focused = "${accent}"

        # Umbriel opens windows at half the screen; full width is what people expect on a laptop,
        # and Mod+R still cycles through the narrower presets
        [layout.scrolling]
        default_extent_fraction = 1.0

        [input.keyboard]
        layout = "${settings.keyboardLayout}"
        variant = "${settings.keyboardVariant}"

        [keybinds]
        "Mod+Return" = { action = "spawn ghostty", repeat = false }
        "Mod+slash" = { action = "cheatsheet-toggle", repeat = false }
        # the lock key niri has; Mod+L stays focus right
        "Mod+Alt+L" = { action = "spawn noctalia msg session lock", repeat = false }
        # Umbriel binds nothing to Print
        "Print" = { action = "spawn noctalia msg screenshot-region", repeat = false }
        "Shift+Print" = { action = "spawn noctalia msg screenshot-fullscreen", repeat = false }
        "Alt+Print" = { action = "spawn noctalia msg screenshot-window", repeat = false }
      '';

      umbrielConfig = pkgs.writeText "umbriel-config.toml" ''
        [include]
        files = ["${package}/share/umbriel/config.toml"]

        [include.optional]
        files = ["${ephemeralConfig}", "~/.config/umbriel/local.toml"]
      '';
    in
    {
      programs.umbriel.enable = true;

      # Umbriel's own defaults, then Ephemeral's, then ~/.config/umbriel/local.toml for your own
      # changes; tables merge, so each file only changes the keys it sets.
      environment.etc."xdg/umbriel/config.toml".source =
        pkgs.runCommand "umbriel-config.toml" { nativeBuildInputs = [ package ]; }
          ''
            HOME=$TMPDIR umbriel config validate -c ${umbrielConfig}
            cp ${umbrielConfig} $out
          '';
    };
in
{
  flake.modules.nixos.umbriel.imports = [
    umbriel
    nixos.noctalia
  ];

  flake.modules.nixos."minimal-umbriel".imports = [
    umbriel
    nixos.noctalia-base
  ];
}
