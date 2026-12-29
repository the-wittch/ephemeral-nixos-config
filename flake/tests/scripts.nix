{ lib, ... }:
{
  perSystem =
    { config, pkgs, ... }:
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
            PLASMA_WALLPAPER = ../../modules/desktop/_plasma-wallpaper.sh;
            # the real one, for the screens; the rest of the tests have a fake
            EPHEMERAL_PROGRAM = lib.getExe' config.packages.ephemeral "ephemeral";
            # what the previous boot's /etc/static leads to
            PREV_STATIC = pkgs.writeTextDir "ephemeral/kept.json" (
              builtins.toJSON {
                entries = [
                  {
                    kind = "directory";
                    path = "/var/lib/kept";
                  }
                ];
              }
            );
            # what packages.nix puts in front of every command
            PRELUDE = pkgs.writeText "prelude.sh" (import ../../modules/packages/_prelude.nix { inherit lib; });
          }
          ''
            bash ${./_scripts.sh}
            touch $out
          '';
    };
}
