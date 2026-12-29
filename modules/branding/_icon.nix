# The app icon at every size a menu or a dock asks for, and a symbolic one
{ pkgs }:
let
  tokens = pkgs.lib.importJSON ./tokens.json;
  snowflake = import ./_snowflake.nix;
  tiled = {
    inherit pkgs;
    tile = tokens.surfaces.background.dark;
    edge = tokens.terminal.brandPrimary.dark;
    # not the wordmark's gradient, whose darker end is lost on the tile
    gradient = [
      tokens.terminal.brandPrimary.dark
      tokens.terminal.brandPrimary.dark
      tokens.terminal.brandSecondary.dark
    ];
  };
  svg = snowflake tiled;
  small = snowflake (tiled // { small = true; });
  # GTK and Qt draw a -symbolic icon in the colour of the text around it
  symbolic = snowflake {
    inherit pkgs;
    fill = "#bebebe";
    small = true;
  };
in
pkgs.runCommand "ephemeral-icon" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
  dir=$out/share/icons/hicolor
  install -D -m 644 ${svg} $dir/scalable/apps/ephemeral.svg
  install -D -m 644 ${symbolic} $dir/symbolic/apps/ephemeral-symbolic.svg
  for size in 16 22 24 32 48 64 128 256; do
    mkdir -p $dir/''${size}x$size/apps
    from=${svg}
    if ((size <= 48)); then from=${small}; fi
    rsvg-convert -w $size -h $size "$from" -o $dir/''${size}x$size/apps/ephemeral.png
  done
''
