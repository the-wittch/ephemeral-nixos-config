{
  flake.modules.nixos.base = {
    nix = {
      settings = {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        trusted-users = [ "root" ];
        allowed-users = [ "@wheel" ];
        auto-optimise-store = true;
      };
      # updates compile some things locally; at idle priority they only get what the desktop
      # isn't using
      daemonCPUSchedPolicy = "idle";
      daemonIOSchedClass = "idle";
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 30d";
      };
    };
  };
}
