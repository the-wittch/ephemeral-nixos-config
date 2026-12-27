{
  config,
  inputs,
  lib,
  ...
}:

let
  readData = import ./settings/_read-data.nix;
  loadSettings = flakeRoot: import ./settings/_load.nix { inherit lib flakeRoot; };

  build =
    name: host:
    let
      settings = loadSettings host.root;
      appsFile = host.root + "/apps.json";
      catalog = config.ephemeral.apps;
      entries =
        let
          json = if builtins.pathExists appsFile then lib.importJSON appsFile else [ ];
        in
        lib.throwIfNot (
          builtins.isList json && lib.all builtins.isString json
        ) "apps.json has to be a list of app names" json;
      unknownUnpicked = builtins.filter (
        id: lib.hasPrefix "-" id && !(catalog ? ${lib.removePrefix "-" id})
      ) entries;
      picked = import ./apps/_picked.nix {
        inherit lib catalog entries;
        inherit (settings) desktop;
      };
      known = builtins.filter (id: catalog ? ${id}) picked;
      inherit (host) hardware;
      full = settings.profile == "full";
      nixos = config.ephemeral.aspects.nixos;
      # they're apps on it
      agentNeedsDesktop = lib.elem settings.sshAgent [
        "bitwarden"
        "1password"
      ];
      agent = if agentNeedsDesktop && settings.desktop == "none" then "desktop" else settings.sshAgent;
      controld = settings.encryptedDns == "controld";
      smbShares = readData (host.root + "/smb-shares") [ ];
      ignored = lib.optionals (!full) (
        lib.optional settings.extras "extras"
        ++ lib.optional (settings.sshAgent != "desktop") "sshAgent"
        ++ lib.optional controld "Control D"
        ++ lib.optional (smbShares != [ ]) "the shares in smb-shares.json"
        ++ lib.optional (lib.any (id: catalog ? ${id}) entries) "the apps in apps.json"
      );
      system = inputs.nixpkgs.lib.nixosSystem {
        modules = [
          nixos.pc
        ]
        ++ (
          if full then
            [
              nixos.full
              nixos.${settings.desktop}
            ]
          else
            [
              nixos.minimal
              nixos."minimal-${settings.desktop}"
            ]
        )
        ++ [
          (
            { config, ... }:
            let
              # what's built was picked from settings.json, before any module was read
              changed = lib.filter (key: config.ephemeral.settings.${key} != settings.${key}) (
                lib.attrNames settings
              );
            in
            {
              warnings =
                lib.optional (ignored != [ ]) ''
                  ${lib.concatStringsSep ", " ignored}: only on the full profile, so nothing happens on this machine (profile is minimal).
                  Set "profile": "full" in settings.json to use them.
                ''
                ++ lib.optional (full && agent != settings.sshAgent) ''
                  sshAgent: ${settings.sshAgent} needs a desktop, so nothing happens on this machine (desktop is none).
                ''
                ++ lib.optional (full && unknownUnpicked != [ ]) ''
                  apps.json: ${lib.concatStringsSep ", " unknownUnpicked} isn't in the app catalog, so it leaves nothing out.
                ''
                ++ lib.optional (changed != [ ]) ''
                  ${lib.concatStringsSep ", " changed}: a module changes it, which may do only half of it. Set it in settings.json instead.
                '';
            }
          )
          # with the file's name, for the error about a bad value in it
          {
            _file = "${toString host.root}/smb-shares.json";
            ephemeral.smbShares = smbShares;
          }
          {
            _file = "${toString host.root}/backup.json";
            ephemeral.backupRepositories = readData (host.root + "/backup") [ ];
          }
          {
            ephemeral.settings = settings;
            ephemeral.pickedApps = picked;
          }
          (
            if builtins.pathExists hardware then
              hardware
            else
              {
                warnings = [
                  "no ${toString hardware}; building without initrd modules or microcode"
                ];
              }
          )
        ]
        ++ map (name: nixos.${name}) (
          lib.attrNames (
            lib.filterAttrs (_: on: on) {
              nvidia = settings.nvidia != "none";
              inherit (settings) laptop fingerprint;
              secure-boot = settings.secureBoot;
              tpm-unlock = settings.tpmUnlock;
              tailscale = settings.useTailscale;
              inherit (settings) server;
              encrypted-dns = settings.encryptedDns != "none" && !controld;
              controld = full && controld;
              # nobody could answer its questions without a screen
              opensnitch = full && settings.useOpenSnitch && settings.desktop != "none";
              extras = full && settings.extras;
              passSshAgent = full && agent == "proton-pass";
              sshAgent =
                full
                && lib.elem agent [
                  "bitwarden"
                  "1password"
                  "custom"
                ];
            }
          )
        )
        ++ lib.optionals full (map (id: catalog.${id}.nixos) known)
        ++ host.modules;
      };
    in
    {
      ${name} = system;
    }
    // lib.optionalAttrs (settings.hostname != name) { ${settings.hostname} = system; };
in
{
  options.ephemeral.hosts = lib.mkOption {
    description = "Machines. Each reads settings.json, smb-shares.json and hardware-configuration.nix from its root.";
    default = { };
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          options = {
            root = lib.mkOption {
              type = lib.types.path;
              description = "Directory holding the machine files, usually the flake root.";
            };
            hardware = lib.mkOption {
              type = lib.types.path;
              default = config.root + "/hardware-configuration.nix";
              defaultText = lib.literalExpression "root + /hardware-configuration.nix";
              description = "What was detected about the machine; building without it gives a warning.";
            };
            modules = lib.mkOption {
              type = lib.types.listOf lib.types.deferredModule;
              default = [ ];
              description = "Extra NixOS modules for this host only.";
            };
          };
        }
      )
    );
  };

  config.flake.nixosConfigurations = lib.concatMapAttrs build config.ephemeral.hosts;
  # checked the way a rebuild checks them, without putting the machine together; the installer
  # reads it to refuse a bad answer in seconds rather than after evaluating the whole system
  config.flake.settings = lib.mapAttrs (_: host: loadSettings host.root) config.ephemeral.hosts;
}
