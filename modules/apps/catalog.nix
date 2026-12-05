{ lib, ... }:
let
  inherit (lib) mkOption types;
  text = types.strMatching "[^,]+";
in
{
  options.ephemeral.apps = mkOption {
    default = { };
    description = "Apps ephemeral-apps offers. Picks are kept in apps.json next to settings.json.";
    type = types.attrsOf (
      types.submodule (
        { name, ... }:
        {
          options = {
            label = mkOption {
              type = text;
              default = name;
            };
            category = mkOption { type = types.enum (import ./_categories.nix); };
            description = mkOption { type = text; };
            package = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Attribute path in pkgs, e.g. kdePackages.kdenlive.";
            };
            flatpak = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Flathub id, installed for the user.";
            };
            fromFlatpak = mkOption {
              type = types.nullOr (
                types.submodule {
                  options = {
                    id = mkOption {
                      type = types.str;
                      description = "The Flathub id it used to be installed as.";
                    };
                    paths = mkOption {
                      type = types.listOf (types.strMatching "(config|data)/[^/]+|\\.[^/]+");
                      description = ''
                        What to copy from ~/.var/app/<id> at the first login after the move:
                        config/x to ~/.config/x, data/x to ~/.local/share/x, .x to ~/.x.
                      '';
                    };
                  };
                }
              );
              default = null;
              description = "Where its data was when it was a Flatpak, for an app that's native now.";
            };
            unfree = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Names for ephemeral.unfreePackages.";
            };
            default = mkOption {
              type = types.bool;
              default = false;
              description = "Picked unless apps.json has -<name>, so an older apps.json keeps it.";
            };
            desktops = mkOption {
              type = types.listOf (
                types.enum [
                  "gnome"
                  "plasma"
                  "niri"
                  "umbriel"
                ]
              );
              default = [ ];
              description = "Only offered and installed on these desktops; empty for all of them.";
            };
            warn = mkOption {
              type = types.nullOr text;
              default = null;
              description = "Shown before the app is added.";
            };
            nixos = mkOption {
              type = types.deferredModule;
              default = { };
            };
            homeManager = mkOption {
              type = types.deferredModule;
              default = { };
            };
          };
        }
      )
    );
  };
}
