{
  flake.modules.nixos.full = {
    services.smartd = {
      enable = true;
      # a VM has no SMART disks; that's not an error
      extraOptions = [
        "-q"
        "nodev0"
      ];
      notifications = {
        # nixpkgs only runs its notify script, the desktop's part included, when mail, wall or x11
        # is on; wall reaches a server's SSH sessions too
        wall.enable = true;
        x11.enable = false;
        systembus-notify.enable = true;
      };
    };
  };
}
