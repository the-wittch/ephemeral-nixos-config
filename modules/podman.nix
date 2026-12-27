{
  flake.modules.nixos.pc = { config, lib, ... }: {
    preservation.preserveAt."/persist".directories = [ "/var/lib/containers" ];

    # rootless; don't add yourself to the podman group, it's root-equivalent
    virtualisation.podman = {
      enable = true;
      dockerCompat = true;
      defaultNetwork.settings.dns_enabled = true;
    };
    # nixpkgs leaves this one empty with autoPrune off, and switching to an empty timer fails
    systemd.timers.podman-prune.enable = lib.mkIf (
      !config.virtualisation.podman.autoPrune.enable
    ) false;
  };
}
