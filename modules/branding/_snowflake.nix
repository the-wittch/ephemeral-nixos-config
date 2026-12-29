# The snowflake as an icon: the website's mark, solid arms that fade towards the right with a few
# squares coming off them, cut from the wallpaper's paths. fill colours it, or gradient, a list of
# colours, runs across it. tile, a colour, puts it on a rounded square with an edge that shows on a
# dark dock. small leaves the squares out and fills the picture, for up to 48 pixels, where they
# would only blur it.
{
  pkgs,
  fill ? "#fff",
  gradient ? null,
  tile ? null,
  edge ? fill,
  small ? false,
}:
let
  inherit (pkgs) lib;
  ink = if gradient == null then fill else "url(#ink)";
  stops = lib.concatStrings (
    lib.imap0 (
      i: c: ''<stop offset="${toString (1.0 * i / (lib.length gradient - 1))}" stop-color="${c}"/>''
    ) gradient
  );
  # the snowflake is 503 across and 436 high, and the squares reach 360 to the right of its middle
  view =
    if small then
      (
        if tile == null then
          {
            x = -256;
            y = -256;
            size = 512;
          }
        else
          {
            x = -320;
            y = -320;
            size = 640;
          }
      )
    else if tile == null then
      {
        x = -255;
        y = -308;
        size = 616;
      }
    else
      {
        x = -376;
        y = -430;
        size = 860;
      };
  # a tile's margin, corner and edge, in the same units
  inset = if small then 0 else view.size / 16;
  side = view.size - 2 * inset;
  line = if small then 20 else 10;
  rect =
    more: grow:
    ''<rect x="${toString (view.x + inset + grow / 2)}" y="${
      toString (view.y + inset + grow / 2)
    }" width="${toString (side - grow)}" height="${toString (side - grow)}" rx="${
      toString (side * 23 / 100 - grow / 2)
    }" ${more}/>'';
  squares = [
    ''x="232" y="-118" width="44" height="44" opacity="0.9"''
    ''x="262" y="12" width="56" height="56" opacity="0.85"''
    ''x="300" y="-58" width="32" height="32" opacity="0.6"''
    ''x="226" y="110" width="36" height="36" opacity="0.7"''
    ''x="336" y="74" width="24" height="24" opacity="0.5"''
  ];
in
pkgs.runCommand "ephemeral-snowflake.svg" { } ''
  {
    echo '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="${toString view.x} ${toString view.y} ${toString view.size} ${toString view.size}">'
    ${lib.optionalString (gradient != null) ''
      echo '<defs><linearGradient id="ink" gradientUnits="userSpaceOnUse" x1="-230" y1="-230" x2="${
        if small then "260" else "340"
      }" y2="230">${stops}</linearGradient></defs>'
    ''}
    ${lib.optionalString (tile != null) ''
      echo '${rect ''fill="${tile}"'' 0}'
      echo '${rect ''fill="none" stroke="${edge}" stroke-opacity="0.3" stroke-width="${toString line}"'' line}'
    ''}
    echo '<defs><mask id="arms" maskUnits="userSpaceOnUse" x="-300" y="-300" width="600" height="600"><g transform="translate(-407.3 715.8)" fill="#fff">'
    sed -n '/^<g transform="translate(1920 900)/,/^<\/g><\/g>/{/^<path /p}' ${../../assets/wallpaper.svg} |
      sed -E 's/ (fill|fill-opacity|opacity|filter|stroke|stroke-width|stroke-linejoin)="[^"]*"//g' |
      ${
        if small then
          "cat"
        else
          # the three on the right, from the bottom up
          "sed -e '/rotate(180 /s|/>| fill-opacity=\"0.85\"/>|' -e '/rotate(240 /s|/>| fill-opacity=\"0.55\"/>|' -e '/rotate(300 /s|/>| fill-opacity=\"0.7\"/>|'"
      }
    echo '</g></mask></defs>'
    echo '<rect x="-260" y="-260" width="520" height="520" fill="${ink}" mask="url(#arms)"/>'
    ${lib.optionalString (!small) (
      lib.concatMapStrings (square: "echo '<rect ${square} fill=\"${ink}\"/>'\n") squares
    )}
    echo '</svg>'
  } >$out
  [ "$(grep -c '^<path d="m .* transform="rotate(' $out)" = 6 ] || { echo "the snowflake's six paths weren't found in wallpaper.svg" >&2; exit 1; }
  ${lib.optionalString (!small) ''
    [ "$(grep -c '^<path d="m .* fill-opacity=' $out)" = 3 ] || { echo "the arms that fade weren't found in wallpaper.svg" >&2; exit 1; }
  ''}
''
