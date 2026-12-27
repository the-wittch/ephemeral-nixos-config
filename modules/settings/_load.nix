let
  readData = import ./_read-data.nix;
in
{
  lib,
  flakeRoot,
  # a missing file must not become username nixuser
  fromSettings ? readData (flakeRoot + "/settings") (throw ''
    settings.json is not in this flake.
    Installed machine:
      ephemeral update
    Or copy /persist/etc/nixos/settings.json next to flake.nix.
  ''),
}:

let
  # Until 7.0.0 the values here were merged over settings.json with usePassSettings. The file isn't
  # read for anything now but to say what a machine would lose without it: a new user, desktop or
  # DNS nobody asked for is worse than a rebuild that stops.
  passFile = flakeRoot + "/settings.from-pass.json";
  passKeys = [
    "hostname"
    "username"
    "diskDevice"
    "swapSize"
    "timeZone"
    "desktop"
  ];
  fromPass =
    let
      read = lib.importJSON passFile;
    in
    if (fromSettings.usePassSettings or false) != true || !builtins.pathExists passFile then
      { }
    else
      lib.getAttrs (lib.filter (key: read ? ${key}) passKeys) read
      # it could only turn Control D on
      // lib.optionalAttrs ((read.useControlD or false) == true && !(small && otherDns)) {
        encryptedDns = "controld";
      };

  given =
    if !(fromSettings ? username) || fromSettings.username == "" then
      throw "settings must set username"
    else
      fromSettings;

  # Until 7.0.0 Control D was a setting of its own, so a machine that has it on goes on using it. It
  # only did something on the full system, where a rebuild refused it next to another DNS. false says
  # nothing: the installer wrote it on every machine without Control D.
  useControlD = given.useControlD or false;
  dns = given.encryptedDns or "none";
  otherDns =
    !lib.elem dns [
      "none"
      "controld"
    ];
  small = (given.profile or "full") == "minimal";
  rest = removeAttrs given [ "useControlD" ];
  withDns =
    if !lib.isBool useControlD then
      throw "useControlD in settings.json has to be true or false, without quotes. Since v7.0.0 it's \"encryptedDns\": \"controld\"."
    else if !useControlD then
      rest
    else if !otherDns then
      lib.warn
        "useControlD is \"encryptedDns\": \"controld\" since v7.0.0. Names go where they did; put that in settings.json and take useControlD out."
        (rest // { encryptedDns = "controld"; })
    else if small then
      lib.warn "useControlD is no longer used, and did nothing on the small install: DNS goes to ${dns}, as before. Delete it from settings.json." rest
    else
      throw ''
        settings.json sets both useControlD and "encryptedDns": ${builtins.toJSON dns}, and DNS can only go to one of them.
        For Control D, set "encryptedDns": "controld". Either way, take useControlD out.
      '';

  # Until 7.2.0 the only other SSH agent was Proton Pass's, with a setting of its own. false says
  # nothing: the installer wrote it on every machine without it.
  usePassSshAgent = given.usePassSshAgent or false;
  withAgent =
    settings:
    let
      rest = removeAttrs settings [ "usePassSshAgent" ];
    in
    if !lib.isBool usePassSshAgent then
      throw "usePassSshAgent in settings.json has to be true or false, without quotes. Since v7.2.0 it's \"sshAgent\": \"proton-pass\"."
    else if !usePassSshAgent then
      rest
    else if given ? sshAgent then
      lib.warn "usePassSshAgent is no longer used, and sshAgent is ${builtins.toJSON given.sshAgent}. Delete usePassSshAgent from settings.json." rest
    else
      lib.warn
        "usePassSshAgent is \"sshAgent\": \"proton-pass\" since v7.2.0. The agent stays on; put that in settings.json and take usePassSshAgent out."
        (rest // { sshAgent = "proton-pass"; });

  # old keys still load, so an upgrade doesn't fail on a settings.json nobody has touched yet
  removed = {
    allowUnfree = "unfree packages are listed in ephemeral.unfreePackages";
    useChezmoi = "chezmoi was dropped in v3.0.0; Home Manager writes the dotfiles";
    chezmoiRepo = "chezmoi was dropped in v3.0.0";
    chezmoiRev = "chezmoi was dropped in v3.0.0";
    useFlakePassCli = "pass-cli always comes from nixpkgs now";
    handheld = "the handheld desktop was taken out in v6.0.0";
    steamRemotePlay = "it came with the handheld work, taken out in v6.0.0";
    usePassSettings = "settings.from-pass.json isn't read since v7.0.0";
    passSettingsVault = "it was for usePassSettings, taken out in v7.0.0";
    passSettingsItem = "it was for usePassSettings, taken out in v7.0.0";
  };
  stale = lib.filter (key: given ? ${key}) (lib.attrNames removed);
  noLonger =
    key:
    lib.warn "settings.${key} is no longer used (${removed.${key}}). Delete it from settings.json.";
  current =
    if (given.desktop or "") == "handheld" then
      throw ''
        The handheld desktop was taken out in v6.0.0.
        Set desktop to plasma, gnome or niri in settings.json.
      ''
    else if (given.controldResolver or "") != "" then
      throw ''
        Don't put controldResolver in settings.
        Write the Control D id to /persist/etc/controld-resolver and set "encryptedDns": "controld".
      ''
    else
      # without usePassSettings nothing would stop a rebuild that loses values, so "delete it" waits
      # until there are none to lose
      lib.foldl' (acc: key: noLonger key acc) (withAgent withDns) (lib.remove "usePassSettings" stale);
  evaluated = lib.evalModules {
    modules = [
      ./_schema.nix
      {
        _file = toString (flakeRoot + "/settings.json");
        ephemeral.settings = removeAttrs current ([ "controldResolver" ] ++ lib.attrNames removed);
      }
    ];
  };
  settings = evaluated.config.ephemeral.settings;

  lost = lib.filterAttrs (key: value: settings.${key} != value) fromPass;
  checked =
    if lost != { } then
      throw ''
        settings.from-pass.json isn't read since v7.0.0, and it has values settings.json doesn't.
        Put these in settings.json, in place of any it has for them:
        ${lib.concatStringsSep ",\n" (
          lib.mapAttrsToList (key: value: "  ${builtins.toJSON key}: ${builtins.toJSON value}") lost
        )}
        Then take "usePassSettings" out of it, delete settings.from-pass.json and run ephemeral update.
        If it asks whether to move to this release, say yes: older ones don't take "controld".
      ''
    else
      lib.warnIf (builtins.pathExists passFile)
        "settings.from-pass.json isn't read since v7.0.0. It could set the hostname, username, disk, swap, time zone, desktop and Control D: copy what you still want from it into settings.json, then delete it."
        (if given ? usePassSettings then noLonger "usePassSettings" settings else settings);
in
# all of them now: a type is only checked once something reads the value, so a mistake in a setting
# that's off would otherwise wait for the day it's turned on
builtins.deepSeq settings checked
