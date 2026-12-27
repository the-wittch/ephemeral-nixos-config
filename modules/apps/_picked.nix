# The apps a machine gets from the entries in its apps.json. scripts/lib/apps.sh and the installer
# have the same rule; tests/app-rule.json has the cases this and apps.sh are checked with.
{
  lib,
  catalog,
  desktop,
  entries,
}:
let
  # "-firefox" unpicks an app that's picked by default
  unpicked = map (lib.removePrefix "-") (builtins.filter (lib.hasPrefix "-") entries);
  listed = builtins.filter (id: !lib.hasPrefix "-" id) entries;
  # without a desktop, only the terminal apps among the defaults
  defaults = lib.attrNames (
    lib.filterAttrs (
      id: app: app.default && !lib.elem id unpicked && (desktop != "none" || app.category == "Terminal")
    ) catalog
  );
  onThisDesktop =
    id: !(catalog ? ${id}) || catalog.${id}.desktops == [ ] || lib.elem desktop catalog.${id}.desktops;
in
builtins.filter onThisDesktop (lib.unique (listed ++ defaults))
