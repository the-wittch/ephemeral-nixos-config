{ inputs, ... }:
{
  ephemeral.apps = {
    steam = {
      label = "Steam";
      category = "Gaming";
      description = "the Steam store with Proton for Windows games";
      unfree = [
        "steam"
        "steam-unwrapped"
      ];
      nixos.programs.steam = {
        enable = true;
        remotePlay.openFirewall = false;
        dedicatedServer.openFirewall = false;
      };
    };
    lutris = {
      label = "Lutris";
      category = "Gaming";
      description = "game launcher for many stores and emulators";
      package = "lutris";
      fromFlatpak = {
        id = "net.lutris.Lutris";
        paths = [
          "config/lutris"
          "data/lutris"
        ];
      };
    };
    heroic = {
      label = "Heroic";
      category = "Gaming";
      description = "Epic and GOG and Amazon games";
      package = "heroic";
      fromFlatpak = {
        id = "com.heroicgameslauncher.hgl";
        paths = [ "config/heroic" ];
      };
    };
    prismlauncher = {
      label = "Prism Launcher";
      category = "Gaming";
      description = "Minecraft launcher";
      package = "prismlauncher";
      fromFlatpak = {
        id = "org.prismlauncher.PrismLauncher";
        paths = [ "data/PrismLauncher" ];
      };
    };
    gamemode = {
      label = "GameMode";
      category = "Gaming";
      description = "raise performance while a game runs";
      nixos.programs.gamemode.enable = true;
    };
    mangohud = {
      label = "MangoHud";
      category = "Gaming";
      description = "FPS and temperature overlay";
      package = "mangohud";
    };
    protonup-qt = {
      label = "ProtonUp-Qt";
      category = "Gaming";
      description = "install Proton-GE and Wine-GE";
      package = "protonup-qt";
    };
    zork = {
      label = "Zork I-III";
      category = "Gaming";
      description = "the Infocom text adventures in a CRT terminal";
      nixos = {
        imports = [ inputs.zork-nix.nixosModules.default ];
        programs.zork-nix.enable = true;
      };
    };
  };
}
