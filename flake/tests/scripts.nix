{ lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      checks.scripts-behaviour =
        pkgs.runCommand "scripts-behaviour"
          {
            nativeBuildInputs = with pkgs; [
              bash
              coreutils
              findutils
              gawk
              gnugrep
              gnused
              jq
              mkpasswd
              openssh
              util-linux
            ];
            SCRIPTS = ../../scripts;
            PASS_LOGGED_IN = ../../modules/_pass-logged-in.sh;
            FROM_FLATPAK = ../../modules/apps/_from-flatpak.sh;
            # what packages.nix puts in front of every command
            PRELUDE = pkgs.writeText "prelude.sh" (import ../../modules/packages/_prelude.nix { inherit lib; });
          }
          ''
            bash ${./_scripts.sh}
            touch $out
          '';
    };
}
