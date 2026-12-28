{ lib, ... }:
{
  perSystem =
    { config, pkgs, ... }:
    {
      # The app's own tests, which are part of its package, and then its window with the real
      # commands behind it.
      checks.ephemeral-desktop = config.packages.ephemeral-desktop.overrideAttrs (old: {
        nativeCheckInputs = old.nativeCheckInputs ++ [
          config.packages.ephemeral
          pkgs.bashNonInteractive
          pkgs.gawk
        ];
        SCRIPTS = ../../scripts;
        PRELUDE = pkgs.writeText "prelude.sh" (import ../../modules/packages/_prelude.nix { inherit lib; });
        postCheck = ''
          on_a_screen bash ${./_small-machine.sh} ${old.passthru.python}/bin/python -W ignore::DeprecationWarning ${./_ephemeral-desktop.py} -v
        '';
      });
    };
}
