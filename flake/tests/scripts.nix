{ lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      checks.scripts-behaviour =
        pkgs.runCommand "scripts-behaviour"
          {
            nativeBuildInputs = with pkgs; [
              # what the commands run with; the interactive one has builtins this one doesn't
              bashNonInteractive
              borgbackup
              coreutils
              findutils
              gawk
              git
              gnugrep
              gnused
              jq
              mkpasswd
              openssh
              util-linux
            ];
            SCRIPTS = ../../scripts;
            BACKUP_PATTERNS = ../../modules/backup-patterns.lst;
            PASS_LOGGED_IN = ../../modules/_pass-logged-in.sh;
            APP_RULE = ../../tests/app-rule.json;
            INSTALL_FLATPAKS = ../../modules/apps/_install-flatpaks.sh;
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
