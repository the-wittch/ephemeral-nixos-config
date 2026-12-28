# Ephemeral in every desktop's app menu, with the wallpaper's snowflake as its icon. It opens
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
      tokens = lib.importJSON ./branding/tokens.json;
      svg = import ./branding/_snowflake.nix {
        inherit pkgs;
        fill = tokens.terminal.brandPrimary.dark;
        tile = tokens.surfaces.surface.dark;
      };
      icon = pkgs.runCommand "ephemeral-icon" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
        dir=$out/share/icons/hicolor
        install -D -m 644 ${svg} $dir/scalable/apps/ephemeral.svg
        for size in 32 48 64 128 256; do
          mkdir -p $dir/''${size}x$size/apps
          rsvg-convert -w $size -h $size ${svg} -o $dir/''${size}x$size/apps/ephemeral.png
        done
      '';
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
