{
  config,
  inputs,
  lib,
  ...
}:
let
  nixos = config.flake.nixosConfigurations.nixos;
  withExtras = nixos.extendModules { modules = [ config.ephemeral.aspects.nixos.extras ]; };
  machine =
    (config.flake.lib.mkFlake {
      inputs.self = {
        outPath = ../tests/machine;
        inputs = { };
      };
      root = ../tests/machine;
    }).nixosConfigurations.nixos;
  # Each ```nix block in docs/ is a module for a machine's modules/ folder. They're loaded together
  # into a GNOME machine on the full profile, so one that uses an option that doesn't exist, or
  # one that's gone, fails here before a reader copies it.
  docExamples =
    let
      blocks =
        file:
        (builtins.foldl'
          (
            acc: line:
            if acc.open == null then
              acc // { open = if line == "```nix" then [ ] else null; }
            else if line == "```" then
              {
                open = null;
                done = acc.done ++ [ (lib.concatStringsSep "\n" acc.open) ];
              }
            else
              acc // { open = acc.open ++ [ line ]; }
          )
          {
            open = null;
            done = [ ];
          }
          (lib.splitString "\n" (builtins.readFile (../docs + "/${file}")))
        ).done;
      pages = lib.filter (lib.hasSuffix ".md") (lib.attrNames (builtins.readDir ../docs));
    in
    lib.concatMap (
      page:
      lib.imap1 (i: builtins.toFile "${lib.removeSuffix ".md" page}-${toString i}.nix") (blocks page)
    ) pages;
  withDocExamples =
    (config.flake.lib.mkFlake {
      inputs.self = {
        outPath = ../tests/gnome-full;
        inputs = { };
      };
      root = ../tests/gnome-full;
      modules = docExamples ++ [
        { ephemeral.hosts.nixos.hardware = ../tests/hardware-configuration.nix; }
      ];
    }).nixosConfigurations.nixos;
  withPassSshAgent = nixos.extendModules {
    modules = [ config.ephemeral.aspects.nixos.passSshAgent ];
  };
  # aspects import what they need, so these work without the full profile around them
  standalone = inputs.nixpkgs.lib.nixosSystem {
    modules = with config.ephemeral.aspects.nixos; [
      pc
      minimal
      minimal-plasma
      passSshAgent
      extras
      ../tests/hardware-configuration.nix
      {
        ephemeral.settings = {
          username = "alice";
          diskDevice = "/dev/vda";
        };
      }
    ];
  };
  withAllApps = nixos.extendModules {
    modules = [
      { ephemeral.pickedApps = lib.attrNames config.ephemeral.apps; }
    ]
    ++ map (app: app.nixos) (lib.attrValues config.ephemeral.apps);
  };
  # what Umbriel has and opens with Document Viewer left out
  withoutPapers =
    let
      host = config.flake.nixosConfigurations.umbriel-full.extendModules {
        modules = [ ({ pkgs, ... }: { ephemeral.noctalia.excludePackages = [ pkgs.papers ]; }) ];
      };
      has = lib.genAttrs [ "papers" "loupe" ] (
        name: lib.any (p: lib.getName p == name) host.config.environment.systemPackages
      );
      opened = host.config.xdg.mime.defaultApplications;
    in
    has
    // {
      pdf = opened ? "application/pdf";
      png = opened ? "image/png";
    };
  # without the ones kept only for older modules
  options = lib.attrNames (
    lib.filterAttrs (_: option: option.visible or true) nixos.options.ephemeral.settings
  );
  # username has none: settings.json has to set it
  defaults = lib.mapAttrs (_: option: option.default) (
    lib.filterAttrs (_: option: option ? default) nixos.options.ephemeral.settings
  );
  rules = import ../modules/settings/_rules.nix;
  settingsRows = lib.filter (lib.hasPrefix "| `") (
    lib.splitString "\n" (builtins.readFile ../docs/settings.md)
  );
  # docs/settings.md has a row for each one, with its default, and every value it can be
  settingsRow =
    name:
    "| `${name}` | ${
      if defaults ? ${name} then "`${builtins.toJSON defaults.${name}}`" else "none"
    } | ";
  unknownRows = lib.filter (
    row: !lib.any (name: lib.hasPrefix "| `${name}` |" row) options
  ) settingsRows;
  undocumented =
    lib.filter (name: !lib.any (lib.hasPrefix (settingsRow name)) settingsRows) options
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: allowed:
        let
          row = lib.findFirst (lib.hasPrefix "| `${name}` |") "" settingsRows;
        in
        map (value: "${name} = ${value}") (lib.filter (value: !lib.hasInfix "`${value}`" row) allowed)
      ) (lib.filterAttrs (_: builtins.isList) rules)
    );
  desktops = lib.remove "none" rules.desktop;
  # each desktop in each profile; tests/<desktop>-<profile> has its settings
  hostsUnderTest = lib.concatMap (
    desktop: map (profile: "${desktop}-${profile}") rules.profile
  ) rules.desktop;
  warningsOf = name: lib.concatStrings config.flake.nixosConfigurations.${name}.config.warnings;
  minimalWarns = warningsOf "plasma-minimal";
  # the cases scripts-behaviour runs scripts/lib/apps.sh through
  appRule = lib.importJSON ../tests/app-rule.json;
  wronglyPicked = lib.filter (
    case:
    lib.naturalSort (
      import ../modules/apps/_picked.nix {
        inherit lib;
        inherit (appRule) catalog;
        inherit (case) desktop;
        entries = case.apps;
      }
    ) != case.picked
  ) appRule.cases;
  # a setting turned on in a module after the machine was put together from settings.json
  forcedWarns =
    lib.concatStrings
      (config.flake.nixosConfigurations.gnome-minimal.extendModules {
        modules = [ { ephemeral.settings.useTailscale = lib.mkForce true; } ];
      }).config.warnings;
  # GNOME and Plasma come with one; without any, GParted and other pkexec apps can't ask for a password
  noPolkitAgent =
    lib.filter
      (
        name:
        let
          c = config.flake.nixosConfigurations.${name}.config;
        in
        !(
          c.services.desktopManager.gnome.enable
          || c.services.desktopManager.plasma6.enable
          || (c.programs.noctalia.enable && c.environment.etc ? "xdg/noctalia/ephemeral.toml")
        )
      )
      (
        lib.concatMap (desktop: [
          "${desktop}-full"
          "${desktop}-minimal"
        ]) desktops
      );
  # docs/customizing.md says anything with an option can be turned off, the theme included
  withoutStylix = lib.concatMapStrings (
    desktop:
    (config.flake.nixosConfigurations."${desktop}-full".extendModules {
      modules = [ { stylix.enable = lib.mkForce false; } ];
    }).config.system.build.toplevel.drvPath
    + "\n"
  ) rules.desktop;
  hostDrvs = lib.concatMapStrings (
    name: config.flake.nixosConfigurations.${name}.config.system.build.toplevel.drvPath + "\n"
  ) hostsUnderTest;

  # A desktop's full and minimal variants have to agree on these, apart from the differences
  # listed below. "plasma:..." allows a difference for one desktop, a bare name for all of them.
  parityOptions = [
    "services.xserver.enable"
    "services.displayManager.gdm.enable"
    "services.displayManager.plasma-login-manager.enable"
    "services.displayManager.noctalia-greeter.enable"
    "services.displayManager.defaultSession"
    "services.greetd.enable"
    "services.desktopManager.plasma6.enable"
    "services.desktopManager.gnome.enable"
    "programs.niri.enable"
    "programs.umbriel.enable"
    "services.gnome.gnome-keyring.enable"
    "services.gnome.gnome-initial-setup.enable"
    "security.pam.services.plasmalogin.kwallet.enable"
    "security.pam.services.greetd.enableGnomeKeyring"
    "security.pam.services.gdm-password.enableGnomeKeyring"
    "services.gvfs.enable"
    "xdg.portal.enable"
    "boot.plymouth.theme"
  ];
  allowedDrift = {
    "persist:/var/lib/opensnitch" = "OpenSnitch is a full-profile option";
    "gnome:services.gnome.gnome-initial-setup.enable" =
      "no difference in practice: for an existing user it only marks itself done and exits (GNOME 40 and later)";
  };
  drift =
    desktop:
    let
      host = profile: config.flake.nixosConfigurations."${desktop}-${profile}".config;
      full = host "full";
      minimal = host "minimal";
      get = c: name: lib.attrByPath (lib.splitString "." name) null c;
      persisted = c: map (d: d.directory) c.preservation.preserveAt."/persist".directories;
      differs = lib.filter (name: get full name != get minimal name) parityOptions;
      onlyOne =
        lib.subtractLists (persisted full) (persisted minimal)
        ++ lib.subtractLists (persisted minimal) (persisted full);
    in
    map (item: { inherit desktop item; }) (differs ++ map (d: "persist:${d}") onlyOne);
  allDrift = lib.concatMap drift desktops;
  # for .github/drv-diff.sh: a refactor that only moves code leaves all of these unchanged
  systemDrvs =
    lib.mapAttrs (
      _: host:
      let
        drv = builtins.tryEval host.config.system.build.toplevel.drvPath;
      in
      # nixos needs a settings.json, which a fresh clone doesn't have
      if drv.success then drv.value else null
    ) config.flake.nixosConfigurations
    // {
      mkflake-machine = machine.config.system.build.toplevel.drvPath;
    };

  allowed = d: allowedDrift ? ${d.item} || allowedDrift ? "${d.desktop}:${d.item}";
  unexplained = map (d: "${d.desktop}: ${d.item}") (lib.filter (d: !allowed d) allDrift);
  stale = lib.filter (key: !lib.any (d: key == d.item || key == "${d.desktop}:${d.item}") allDrift) (
    lib.attrNames allowedDrift
  );
in
{
  ephemeral.hosts = lib.genAttrs hostsUnderTest (name: {
    root = ../tests/${name};
    hardware = ../tests/hardware-configuration.nix;
  });

  perSystem =
    { config, pkgs, ... }:
    {
      legacyPackages.systemDrvs = systemDrvs;

      checks = {
        config-eval = pkgs.runCommand "config-eval" { } ''
          echo ${lib.escapeShellArg nixos.config.networking.hostName} > "$out"
        '';
        scripts = pkgs.linkFarmFromDrvs "scripts" (lib.attrValues config.packages);
        extras-eval = pkgs.writeText "extras-eval" (
          builtins.unsafeDiscardStringContext withExtras.config.system.build.toplevel.drvPath
        );
        aspect-deps = pkgs.writeText "aspect-deps" (
          builtins.unsafeDiscardStringContext standalone.config.system.build.toplevel.drvPath
        );
        pass-ssh-agent-eval = pkgs.writeText "pass-ssh-agent-eval" (
          builtins.unsafeDiscardStringContext withPassSshAgent.config.system.build.toplevel.drvPath
        );
        mkflake-eval =
          assert lib.assertMsg (
            machine.config.environment.etc ? ephemeral-fixture
          ) "lib.mkFlake didn't load the machine's own modules/";
          # apps.json: -firefox unticks a default, discover is Plasma only, steam is listed
          assert lib.assertMsg (
            let
              picked = machine.config.ephemeral.pickedApps;
            in
            lib.elem "steam" picked
            && lib.elem "vlc" picked
            && lib.elem "gnome-tweaks" picked
            && !lib.elem "firefox" picked
            && !lib.elem "discover" picked
          ) "apps.json picks came out wrong: ${toString machine.config.ephemeral.pickedApps}";
          pkgs.writeText "mkflake-eval" (
            builtins.unsafeDiscardStringContext (
              machine.config.system.build.toplevel.drvPath + "\n" + machine.config.system.build.vm.drvPath
            )
          );
        docs-examples =
          assert lib.assertMsg (
            lib.length docExamples >= 10
          ) "found ${toString (lib.length docExamples)} nix blocks in docs/; the extraction has broken";
          pkgs.writeText "docs-examples" (
            builtins.unsafeDiscardStringContext withDocExamples.config.system.build.toplevel.drvPath
          );
        desktops-eval =
          assert lib.assertMsg
            (lib.hasInfix "extras, sshAgent, Control D, the shares in smb-shares.json: only on the full profile" minimalWarns)
            "profile minimal didn't warn about full-only settings:\n${minimalWarns}";
          assert lib.assertMsg (
            !lib.hasInfix "only on the full profile" (warningsOf "niri-full")
          ) "profile full warned about full-only settings";
          assert lib.assertMsg (lib.hasInfix "useTailscale: a module changes it" forcedWarns)
            "changing a setting in a module gave no warning:\n${forcedWarns}";
          assert lib.assertMsg (
            noPolkitAgent == [ ]
          ) "nothing asks for a password for pkexec on: ${toString noPolkitAgent}";
          assert lib.assertMsg (
            withoutPapers == {
              papers = false;
              loupe = true;
              pdf = false;
              png = true;
            }
          ) "ephemeral.noctalia.excludePackages left out the wrong things: ${builtins.toJSON withoutPapers}";
          pkgs.writeText "desktops-eval" (builtins.unsafeDiscardStringContext hostDrvs);
        without-stylix = pkgs.writeText "without-stylix" (
          builtins.unsafeDiscardStringContext withoutStylix
        );
        desktop-parity =
          assert lib.assertMsg (unexplained == [ ]) ''
            full and minimal differ here. Fix it, or add it to allowedDrift in flake/checks.nix with the reason:
              ${lib.concatStringsSep "\n  " unexplained}
          '';
          assert lib.assertMsg (stale == [ ]) ''
            allowedDrift lists differences that are gone; remove them:
              ${lib.concatStringsSep "\n  " stale}
          '';
          pkgs.runCommand "desktop-parity" { } "touch $out";
        apps-eval =
          assert lib.assertMsg (
            wronglyPicked == [ ]
          ) "a rebuild picks other apps for: ${builtins.toJSON wronglyPicked}";
          pkgs.writeText "apps-eval" (
            builtins.unsafeDiscardStringContext withAllApps.config.system.build.toplevel.drvPath
          );
        settings-example =
          assert lib.assertMsg (undocumented == [ ])
            "docs/settings.md needs a row with the default from modules/settings/_schema.nix, and every value, for: ${toString undocumented}";
          assert lib.assertMsg (
            unknownRows == [ ]
          ) "docs/settings.md has rows for settings there aren't: ${toString unknownRows}";
          pkgs.runCommand "settings-example" { } "touch $out";
      };
    };
}
