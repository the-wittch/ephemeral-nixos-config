# The Ephemeral app on GNOME and Plasma, for what the panel does on niri and Umbriel. It takes the
# place of the menu entry that opens `ephemeral tui`, and has one for that itself. The small install
# doesn't have the commands it needs.
{ config, withSystem, ... }:
let
  nixos = config.ephemeral.aspects.nixos;

  app =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ nixos.snapshot-dates ];
      ephemeral.app.enable = lib.mkDefault true;
      ephemeral.app.inMenu = config.ephemeral.app.enable;
      environment.systemPackages = lib.mkIf config.ephemeral.app.enable [
        (withSystem pkgs.stdenv.hostPlatform.system ({ config, ... }: config.packages.ephemeral-desktop))
      ];
    };
in
{
  # in base, so a module for every desktop can set it
  flake.modules.nixos.base =
    { lib, ... }:
    {
      options.ephemeral.app = {
        enable = lib.mkEnableOption "the Ephemeral app, which is on for GNOME and Plasma on the full system, and only there";
        inMenu = lib.mkOption {
          type = lib.types.bool;
          default = false;
          internal = true;
          description = "Whether the app is installed, in place of the terminal's menu entry.";
        };
      };
    };

  flake.modules.nixos.gnome = app;
  flake.modules.nixos.plasma = app;

  perSystem =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      # its tests run as part of the build
      packages.ephemeral-desktop = pkgs.callPackage ./app/_package.nix {
        commands = lib.attrValues config.legacyPackages.ephemeralTools;
      };
    };
}
