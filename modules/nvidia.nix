{
  flake.modules.nixos.nvidia =
    { config, ... }:
    let
      open = config.ephemeral.settings.nvidia == "open";
      drivers = config.boot.kernelPackages.nvidiaPackages;
    in
    {
      ephemeral.unfreePackages = [
        "nvidia-x11"
        "nvidia-settings"
        "nvidia-kernel-modules"
      ];

      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.graphics.enable = true;
      hardware.nvidia = {
        inherit open;
        package = if open then drivers.stable else drivers.legacy_580;
        modesetting.enable = true;
        nvidiaSettings = true;
        # Saves the card's memory across suspend; without it a Wayland session often comes back
        # black or with broken windows. Untested here: nobody has an NVIDIA laptop on it yet.
        powerManagement.enable = config.ephemeral.settings.laptop;
      };
      # the driver saves that memory in /tmp by default, which is in RAM here and can be smaller
      # than the card's; /var/tmp is on the encrypted disk and wiped at the next boot
      boot.kernelParams = [ "nvidia.NVreg_TemporaryFilePath=/var/tmp" ];
    };
}
