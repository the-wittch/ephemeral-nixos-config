# The art cut from assets/wallpaper.svg. A changed svg can leave an icon with only its tile, which
# is still a good PNG, so the snowflake itself is measured here.
{
  perSystem =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      editions = lib.attrNames (import ../../modules/branding/_editions.nix);
      # each takes its own way through the script
      shapes = {
        ordinary = {
          width = 480;
          height = 270;
        };
        wide = {
          width = 645;
          height = 270;
        };
        tall = {
          width = 270;
          height = 480;
        };
      };
      icon = import ../../modules/branding/_icon.nix { inherit pkgs; };
    in
    {
      # the tables, the swatches, and how readable each pair is
      checks.palette = pkgs.runCommand "palette" { nativeBuildInputs = [ config.packages.palette ]; } ''
        cp -r --no-preserve=mode ${../../docs} docs
        palette
        diff -r ${../../docs} docs || { echo "docs/palette.md is behind the tokens: nix run path:.#palette" >&2; exit 1; }
        touch $out
      '';

      checks.branding =
        pkgs.runCommand "branding"
          {
            nativeBuildInputs = [
              pkgs.librsvg
              (pkgs.python3.withPackages (p: [
                p.numpy
                p.pillow
              ]))
            ];
            tiny = pkgs.linkFarm "tiny" (
              lib.concatMap (
                edition:
                lib.mapAttrsToList (shape: size: {
                  name = "${edition}-${shape}.png";
                  path = import ../../modules/branding/_wallpaper.nix ({ inherit pkgs edition; } // size);
                }) shapes
              ) editions
            );
          }
          ''
            rsvg-convert -w 128 -h 128 ${icon}/share/icons/hicolor/symbolic/apps/ephemeral-symbolic.svg -o symbolic.png
            python3 ${pkgs.writeText "branding.py" ''
              import sys
              import numpy as np
              from PIL import Image
              sys.path.insert(0, sys.argv[1])

              def read(path, mode):
                  return np.asarray(Image.open(path).convert(mode)).astype(int)

              def luminance(rgb):
                  v = rgb / 255
                  return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4) @ (0.2126, 0.7152, 0.0722)

              def snowflake(shape, what):
                  # the arms cover about a third of their own box, with a hole in the middle
                  rows, cols = np.where(shape)
                  assert rows.size, f"{what}: nothing is drawn"
                  box = shape[rows.min() : rows.max() + 1, cols.min() : cols.max() + 1]
                  assert 0.25 < box.mean() < 0.9, f"{what}: covers {box.mean():.0%} of its box"
                  assert box.shape[0] > 0.45 * shape.shape[0], f"{what}: too small, {box.shape}"
                  x, y = (cols.min() + cols.max()) // 2, shape.shape[0] // 2
                  assert not shape[y - 1 : y + 2, x - 1 : x + 2].all(), f"{what}: no hole in the middle"

              for size in (16, 22, 24, 32, 48, 64, 128, 256):
                  img = read(f"${icon}/share/icons/hicolor/{size}x{size}/apps/ephemeral.png", "RGBA")
                  assert img.shape[:2] == (size, size)
                  # against the tile, past its edge line
                  rim = size // 8
                  inner = img[rim:-rim, rim:-rim]
                  apart = np.abs(inner[..., :3] - inner[0, inner.shape[1] // 2, :3]).sum(-1)
                  shape = apart > 0.4 * max(apart.max(), 150)
                  snowflake(shape, f"the {size} px icon")
                  # each half of it stands out from the tile
                  if size >= 32:
                      light = luminance(inner[..., :3]) + 0.05
                      ratio = light / light[0, inner.shape[1] // 2]
                      for half, side in (np.s_[:, : size // 2 - rim], "left"), (np.s_[:, size // 2 - rim :], "right"):
                          got = np.median(ratio[half][apart[half] > 60])
                          assert got > 3, f"the {size} px icon: its {side} half is {got:.1f}:1 on the tile"
              snowflake(read("symbolic.png", "RGBA")[..., 3] > 127, "the symbolic icon")

              for edition in "${lib.concatStringsSep " " editions}".split():
                  for shape, size in ("ordinary", (270, 480)), ("wide", (270, 645)), ("tall", (480, 270)):
                      what = f"{edition}, {shape}"
                      img = read(f"{sys.argv[1]}/{edition}-{shape}.png", "RGB")
                      assert img.shape[:2] == size, f"{what}: {img.shape}"
                      drawn = np.abs(np.diff(img, axis=1)).sum(-1).max()
                      # the Ambient one has no edges; the others have a snowflake
                      assert (drawn <= 6) if edition == "ambient" else (drawn > 15), f"{what}: the sharpest step is {drawn}"
            ''} $tiny
            touch $out
          '';
    };
}
