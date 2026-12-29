# Ephemeral in every desktop's app menu, with the snowflake as its icon. It opens
# `ephemeral tui` in $TERMINAL itself: GNOME and Plasma would otherwise pick a terminal of their
# own for a Terminal=true entry.
{
  flake.modules.nixos.graphical =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      icon = import ./branding/_icon.nix { inherit pkgs; };
      open = pkgs.writeShellScript "ephemeral-open" ''
        exec "''${TERMINAL:-ghostty}" -e ephemeral tui
      '';
      entry = pkgs.makeDesktopItem {
        name = "ephemeral";
        desktopName = "Ephemeral";
        comment = "Apps, updates, backups, snapshots and checks for this machine";
        exec = "${open}";
        icon = "ephemeral";
        categories = [
          "System"
          "Settings"
        ];
        keywords = [
          "apps"
          "update"
          "backup"
          "snapshot"
          "doctor"
          "persistence"
          "nixos"
        ];
      };
    in
    {
      # the app has an entry of its own
      environment.systemPackages = [ icon ] ++ lib.optional (!config.ephemeral.app.inMenu) entry;
    };
}
