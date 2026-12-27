{
  flake.modules.nixos.base =
    { config, lib, ... }:
    {
      networking.hostName = config.ephemeral.settings.hostname;
      nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
      # What a machine was installed with, never raised here: services read it to know which format
      # their data is in. A new machine can set its own, as docs/customizing.md says.
      system.stateVersion = lib.mkDefault "25.05";

      # systemd waits 90 seconds for a service that won't stop, which holds up every shutdown it
      # happens on; nothing here needs that long to save its state
      systemd.settings.Manager.DefaultTimeoutStopSec = "20s";
      systemd.user.settings.Manager.DefaultTimeoutStopSec = "20s";
    };
}
