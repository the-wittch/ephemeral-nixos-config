# The wallpaper's snowflake as a small icon: two bands knocked sideways and a few pixels breaking
# off its right side, as on the wallpaper. They're big enough to still show at about 22 pixels
# across. fill colours it; tile, when set, puts it on a rounded square of that colour, as an app
# icon.
{
  pkgs,
  fill,
  tile ? null,
}:
let
  # the snowflake's own box, and a larger one around it for the tile's margin
  view = if tile == null then "127.3 -1005.8 580 580" else "57.3 -1075.8 720 720";
in
pkgs.runCommand "ephemeral-snowflake.svg" { } ''
  {
    echo '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="128" height="128" viewBox="${view}">'
    ${pkgs.lib.optionalString (tile != null) ''
      echo '<rect x="57.3" y="-1075.8" width="720" height="720" rx="160" fill="${tile}"/>'
    ''}
    echo '<defs><g id="f">'
    sed -n '/^<g transform="translate(1920 900)/,/^<\/g><\/g>/{/^<path /p}' ${../../assets/wallpaper.svg} |
      sed -E 's/ fill="[^"]*"/ fill="${fill}"/; s/ (fill-opacity|opacity|filter|stroke|stroke-width|stroke-linejoin)="[^"]*"//g'
    cat <<'EOF'
  </g>
  <clipPath id="rest"><path d="M 0 -1100 H 800 V -812 H 0 Z M 0 -778 H 800 V -626 H 0 Z M 0 -600 H 800 V -300 H 0 Z"/></clipPath>
  <clipPath id="band1"><rect x="0" y="-812" width="800" height="34"/></clipPath>
  <clipPath id="band2"><rect x="0" y="-626" width="800" height="26"/></clipPath>
  </defs>
  <use xlink:href="#f" clip-path="url(#rest)"/>
  <g clip-path="url(#band1)"><use xlink:href="#f" transform="translate(34 0)"/></g>
  <g clip-path="url(#band2)"><use xlink:href="#f" transform="translate(-30 0)"/></g>
  <rect x="648" y="-738" width="34" height="34" fill="${fill}" opacity="0.9"/>
  <rect x="666" y="-682" width="24" height="24" fill="${fill}" opacity="0.6"/>
  <rect x="622" y="-790" width="20" height="20" fill="${fill}" opacity="0.45"/>
  </svg>
  EOF
  } >$out
  [ "$(grep -c 'transform="rotate(' $out)" = 6 ] || { echo "the snowflake's six paths weren't found in wallpaper.svg" >&2; exit 1; }
''
