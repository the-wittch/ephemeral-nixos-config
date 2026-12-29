# One edition of the wallpaper at one size, as a PNG. The editions are in _wallpaper.py; docs/appearance.md
# says what each is for.
{
  pkgs,
  edition,
  width ? 3840,
  height ? 2160,
}:
pkgs.runCommand "ephemeral-${edition}-${toString width}x${toString height}.png"
  {
    nativeBuildInputs = [
      pkgs.librsvg
      (pkgs.python3.withPackages (p: [
        p.numpy
        p.pillow
      ]))
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.jetbrains-mono ]; };
  }
  ''
    python3 ${./_wallpaper.py} ${edition} ${toString width} ${toString height} \
      ${../../assets/wallpaper.svg} ${./tokens.json} $out
  ''
