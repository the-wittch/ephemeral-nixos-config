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
      home-manager.sharedModules = [ homeManager.stylix ];

      stylix = {
        enable = true;
        polarity = "dark";
        # the boot splash is our own, in modules/splash
        targets.plymouth.enable = false;
        # inline, so evaluating doesn't need base16-schemes built
        base16Scheme = {
          system = "base16";
          name = "Catppuccin Mocha";
          author = "https://github.com/catppuccin/catppuccin";
          variant = "dark";
          palette = {
            base00 = "#1e1e2e";
            base01 = "#313244";
            base02 = "#45475a";
            base03 = "#6c7086";
            base04 = "#a6adc8";
            base05 = "#cdd6f4";
            base06 = "#f5e0dc";
            base07 = "#b4befe";
            base08 = "#f38ba8";
            base09 = "#fab387";
            base0A = "#f9e2af";
            base0B = "#a6e3a1";
            base0C = "#94e2d5";
            base0D = "#89b4fa";
            base0E = "#cba6f7";
            base0F = "#f2cdcd";
          };
        };
        image = "${config.ephemeral.wallpaper}/share/backgrounds/ephemeral/wallpaper.png";

        # would rebuild gnome-shell and others from source
        overlays.enable = false;

        fonts = {
          sansSerif = {
            package = pkgs.noto-fonts;
            name = "Noto Sans";
          };
          serif = {
            package = pkgs.noto-fonts;
            name = "Noto Serif";
          };
          monospace = {
            package = pkgs.jetbrains-mono;
            name = "JetBrains Mono";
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
        lib.mkIf config.services.displayManager.noctalia-greeter.enable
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

  # plasma-home.nix reads Stylix's fonts too
  flake.modules.nixos.plasma.imports = [ nixos.stylix ];
  flake.modules.homeManager.plasma.stylix.targets.qt.enable = false;
}
