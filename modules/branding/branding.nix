# The wallpaper, the welcome screen's logo and the design tokens, for the installer, which takes
# them from the release it pins instead of from files inside it, and the art that isn't on a
# machine: every wallpaper at every size, and sheets to look it all over.
{
  perSystem =
    { lib, pkgs, ... }:
    let
      tokens = lib.importJSON ./tokens.json;
      snowflake = import ./_snowflake.nix;
      editions = import ./_editions.nix;
      wallpaper = edition: size: import ./_wallpaper.nix ({ inherit pkgs edition; } // size);
      named = size: "${toString size.width}x${toString size.height}";
      each =
        sizes:
        lib.concatMap (
          size:
          map (edition: {
            name = "${edition}-${named size}.png";
            path = wallpaper edition size;
          }) (lib.attrNames editions)
        ) sizes;
      size = width: height: { inherit width height; };
      hd = size 1920 1080;
      wide = size 3440 1440;
      tall = size 1440 2560;
    in
    {
      packages = {
        wallpaper = pkgs.runCommand "wallpaper.svg" { } "cp ${../../assets/wallpaper.svg} $out";
        design-tokens = pkgs.runCommand "design-tokens.json" { } "cp ${./tokens.json} $out";
        welcome-logo = import ./_logo.nix {
          inherit pkgs;
          cols = 48;
          rows = 14;
        };

        # writes the tables and swatches of docs/palette.md again
        palette = pkgs.writeShellApplication {
          name = "palette";
          runtimeInputs = [ pkgs.python3 ];
          text = ''
            python3 ${./_palette.py} ${./tokens.json} ${pkgs.writeText "base16.json" (builtins.toJSON (import ./_base16.nix))} "''${1:-docs}"
          '';
        };

        # nixos logo by simon frankau, tim cuthbertson and daniel baker. cc-by-4.0, github.com/NixOS/branding
        wallpapers = pkgs.linkFarm "ephemeral-wallpapers" (each [
          hd
          (size 3840 2160)
          wide
          tall
        ]);

        art-previews =
          pkgs.runCommand "ephemeral-art-previews"
            {
              nativeBuildInputs = [
                pkgs.librsvg
                (pkgs.python3.withPackages (p: [ p.pillow ]))
              ];
              walls = pkgs.linkFarm "walls" (
                each [
                  hd
                  wide
                  tall
                ]
                ++ [
                  {
                    name = "dissolve-1536x640.png";
                    path = wallpaper "dissolve" (size 1536 640);
                  }
                ]
              );
              icons = import ./_icon.nix { inherit pkgs; };
              bar = snowflake {
                inherit pkgs;
                fill = tokens.surfaces.text.dark;
                small = true;
              };
              dark = snowflake {
                inherit pkgs;
                fill = tokens.surfaces.background.dark;
                small = true;
              };
              mark = snowflake {
                inherit pkgs;
                inherit (tokens) gradient;
              };
            }
            ''
              mkdir -p $out shots
              for size in 16 22 24 32 48 64; do
                rsvg-convert -w $size -h $size $bar -o shots/bar-$size.png
                rsvg-convert -w $size -h $size $dark -o shots/dark-$size.png
              done
              for size in 16 22 24 32 48 64 128 256; do
                cp $icons/share/icons/hicolor/''${size}x$size/apps/ephemeral.png shots/app-$size.png
              done
              # without the empty space above and below it
              sed 's/viewBox="[^"]*"/viewBox="-250 -250 620 500"/; s/width="128" height="128"/width="620" height="500"/' $mark >mark.svg
              rsvg-convert mark.svg -o shots/mark.png
              python3 ${./_previews.py} ${./tokens.json} \
                ${pkgs.ibm-plex.override { families = [ "sans" ]; }} ${pkgs.jetbrains-mono} $walls shots $out
            '';
      };
    };
}
