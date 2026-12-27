{ config, inputs, ... }:
let
  inherit (config.ephemeral.aspects) nixos homeManager;
in
{
  # import this, not home-manager's module, from anything that sets home-manager options
  flake.modules.nixos.home-manager =
    { config, ... }:
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        backupFileExtension = "hm-backup";
        # a program can replace the same file again; without this the old backup stops every dotfile
        overwriteBackup = true;
        sharedModules = [
          homeManager.base
          homeManager.dotfiles
        ];
        users.${config.ephemeral.settings.username} = { };
      };
    };

  flake.modules.nixos.full.imports = [ nixos.home-manager ];

  flake.modules.homeManager.base =
    { lib, osConfig, ... }:
    let
      user = osConfig.ephemeral.settings.username;
    in
    {
      home.username = user;
      home.homeDirectory = "/home/${user}";
      home.stateVersion = lib.mkDefault "25.05";
    };
}
