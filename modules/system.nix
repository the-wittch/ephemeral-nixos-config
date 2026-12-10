{
  flake.modules.nixos.base =
    { config, lib, ... }:
    {
      networking.hostName = config.ephemeral.settings.hostname;
      nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
      system.stateVersion = "25.05";

      # systemd waits 90 seconds for a service that won't stop, which holds up every shutdown it
      # happens on; nothing here needs that long to save its state
      systemd.settings.Manager.DefaultTimeoutStopSec = "20s";
      systemd.user.settings.Manager.DefaultTimeoutStopSec = "20s";
    };
}
