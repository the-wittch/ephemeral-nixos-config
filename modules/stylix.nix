{ config, inputs, ... }:
let
  inherit (config.ephemeral.aspects) nixos homeManager;
in
{
  flake.modules.nixos.full.imports = [ nixos.stylix ];

  flake.modules.nixos.stylix =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        inputs.stylix.nixosModules.stylix
        nixos.home-manager
      ];
      # Stylix has Home Manager options only while it's on
      home-manager.sharedModules = lib.mkIf config.stylix.enable [ homeManager.stylix ];

      stylix = {
        enable = true;
        polarity = "dark";
        # the boot splash is our own, in modules/splash
        targets.plymouth.enable = false;
        # The site's palette, from modules/branding/tokens.json. The accent goes in base0D, the
        # slot Stylix's targets take their accent from (GTK, Noctalia, the login screen), so the
        # desktop's accent is the site's lavender; a terminal's "blue" is that lavender too.
        base16Scheme =
          let
            t = lib.importJSON ./branding/tokens.json;
            c = name: (t.terminal.${name} or t.surfaces.${name}).dark;
          in
          {
            system = "base16";
            name = "Ephemeral";
            author = "Ephemeral Nix, from https://ephemeral-nix.sh";
            variant = "dark";
            palette = {
              base00 = c "background";
              base01 = c "surface";
              base02 = c "surfaceSelected";
              base03 = c "faint";
              base04 = c "muted";
              base05 = c "text";
              base06 = c "textStrong";
              base07 = c "textStrong";
              base08 = c "critical";
              base09 = c "pink";
              base0A = c "warning";
              base0B = c "success";
              base0C = c "brandSecondary";
              base0D = c "brandPrimary";
              base0E = c "brandHighlight";
              base0F = c "line";
            };
          };
        image = "${config.ephemeral.wallpaper}/share/backgrounds/ephemeral/wallpaper.png";

        # would rebuild gnome-shell and others from source
        overlays.enable = false;

        fonts = {
          # the site's faces; Noto, below, still covers the scripts and symbols Plex lacks
          sansSerif = {
            package = pkgs.ibm-plex.override { families = [ "sans" ]; };
            name = (lib.importJSON ./branding/tokens.json).fonts.sans;
          };
          serif = {
            package = pkgs.noto-fonts;
            name = "Noto Serif";
          };
          monospace = {
            package = pkgs.jetbrains-mono;
            name = (lib.importJSON ./branding/tokens.json).fonts.mono;
          };
          emoji = {
            package = pkgs.noto-fonts-color-emoji;
            name = "Noto Color Emoji";
          };
        };

        cursor = {
          package = pkgs.catppuccin-cursors.mochaDark;
          name = "catppuccin-mocha-dark-cursors";
          size = 24;
        };

        # a browser policy: "managed by your organization"
        targets.chromium.enable = false;
      };

      # Stylix has no target for Noctalia's greeter; these are the colours its Noctalia target
      # gives the shell. Without the scheme picker, the login screen can't be switched off them.
      services.displayManager.noctalia-greeter =
        lib.mkIf (config.stylix.enable && config.services.displayManager.noctalia-greeter.enable)
          {
            cursorTheme = {
              inherit (config.stylix.cursor) package name;
            };
            settings.cursor.size = config.stylix.cursor.size;
            settings.appearance = with config.lib.stylix.colors.withHashtag; {
              scheme = "Synced";
              scheme_selector_position = "hidden";
              font_family = config.stylix.fonts.sansSerif.name;
              wallpaper = {
                path = "${config.stylix.image}";
                fill_mode = "crop";
              };
              palette = {
                primary = base0D;
                on_primary = base00;
                secondary = base0E;
                on_secondary = base00;
                tertiary = base0C;
                on_tertiary = base00;
                error = base08;
                on_error = base00;
                surface = base00;
                on_surface = base05;
                surface_variant = base01;
                on_surface_variant = base04;
                outline = base03;
                shadow = base00;
                hover = base0C;
                on_hover = base00;
              };
            };
          };
    };

  flake.modules.homeManager.stylix.stylix.targets = {
    gnome.image.enable = false;
    kde.useWallpaper = false;
    # makes settings.json read-only
    vscode.enable = false;
    # unused, and warns about a renamed option
    rofi.enable = false;
  };

  flake.modules.nixos.gnome =
    { lib, pkgs, ... }:
    {
      imports = [ nixos.stylix ];
      # the gnome platform theme (qgnomeplatform) breaks qt tray icons on wayland
      stylix.targets.qt.platform = lib.mkForce "qtct";
      # Stylix leaves GNOME's own wallpapers out (excludePackages); they stay there to pick
      environment.systemPackages = [ pkgs.gnome-backgrounds ];
    };

  flake.modules.nixos.plasma =
    { config, lib, ... }:
    {
      imports = [ nixos.stylix ];
      home-manager.sharedModules = lib.mkIf config.stylix.enable [
        {
          stylix.targets.qt.enable = false;
          # its look-and-feel is reapplied on every rebuild and would put the Stylix palette back over
          # the wallpaper colors; plasma-home.nix sets the fonts and the cursor
          stylix.targets.kde.enable = false;
        }
      ];
    };

  # a server only shows a terminal: no GTK and Qt themes, cursor or fonts for it
  flake.modules.nixos.none =
    { config, lib, ... }:
    let
      off =
        names:
        lib.genAttrs names (_: {
          enable = false;
        });
    in
    {
      imports = [ nixos.stylix ];
      stylix.cursor = lib.mkForce null;
      stylix.targets = off [
        "font-packages"
        "fontconfig"
        "gtk"
        "qt"
      ];
      home-manager.sharedModules = lib.mkIf config.stylix.enable [
        {
          stylix.targets = off [
            "blender"
            "font-packages"
            "fontconfig"
            "gnome"
            "gtk"
            "kde"
            "qt"
          ];
        }
      ];
    };
}
