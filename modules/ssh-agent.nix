{ config, ... }:
let
  inherit (config.ephemeral.aspects) nixos;
  hm = config.ephemeral.aspects.homeManager;
in
{
  # The agents that something else runs: the Bitwarden and 1Password apps, or the user. Proton
  # Pass's is a service of ours, in pass-ssh-agent.nix.
  flake.modules.nixos.sshAgent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.ephemeral) settings;
    in
    {
      imports = [ nixos.home-manager ];
      home-manager.sharedModules = [ hm.sshAgent ];

      assertions = [
        {
          assertion = settings.sshAgent != "custom" || settings.sshAgentSocket != "";
          message = "\"sshAgent\": \"custom\" needs the agent's socket in sshAgentSocket.";
        }
      ];

      # gcr would take over SSH_AUTH_SOCK for the whole session
      services.gnome.gcr-ssh-agent.enable = false;

      environment.systemPackages = lib.mkIf (settings.sshAgent == "bitwarden") [ pkgs.bitwarden-desktop ];

      programs._1password-gui = lib.mkIf (settings.sshAgent == "1password") {
        enable = true;
        # it asks for the login password or a fingerprint through polkit
        polkitPolicyOwners = [ settings.username ];
      };
      ephemeral.unfreePackages = lib.mkIf (settings.sshAgent == "1password") [ "1password" ];
    };

  flake.modules.homeManager.sshAgent =
    { lib, osConfig, ... }:
    let
      inherit (osConfig.ephemeral) settings;
      # under the home folder, or from / on
      path =
        {
          bitwarden = "~/.bitwarden-ssh-agent.sock";
          "1password" = "~/.1password/agent.sock";
        }
        .${settings.sshAgent} or settings.sshAgentSocket;
      under = home: if lib.hasPrefix "~/" path then home + lib.removePrefix "~" path else path;
    in
    {
      systemd.user.sessionVariables.SSH_AUTH_SOCK = under "\${HOME}";
      home.sessionVariables.SSH_AUTH_SOCK = under "$HOME";
    };
}
