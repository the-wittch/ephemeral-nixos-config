{ config, lib, ... }:
let
  # each optional feature on its own, and all of them at once; the desktop hosts switch none on
  hosts = [
    "feat-all"
    "feat-laptop"
    "feat-network"
    "feat-nvidia-legacy"
    "feat-nvidia-open"
    "feat-pass"
    "feat-server"
  ];
  # what SSH_AUTH_SOCK is in a shell, and in what the desktop starts
  agentSocket =
    c:
    let
      user = c.home-manager.users.alice;
    in
    [
      (user.home.sessionVariables.SSH_AUTH_SOCK or null)
      (user.systemd.user.sessionVariables.SSH_AUTH_SOCK or null)
    ];
  hasApp = c: name: lib.any (p: lib.getName p == name) c.environment.systemPackages;
  host = name: config.flake.nixosConfigurations.${name}.config;
  # evaluating them catches option renames; this checks each feature is really switched on
  expect = {
    feat-all =
      c:
      c.hardware.nvidia.open
      && c.services.tailscale.enable
      && c.fileSystems ? "/mnt/files"
      # its settings.json has the useControlD from before 7.0.0, and the usePassSshAgent from before 7.2.0
      && c.systemd.services ? controld-resolver
      && c.home-manager.users.alice.systemd.user.services ? proton-pass-ssh-agent
      && c.ephemeral.settings.usePassSshAgent
      && c.boot.loader.limine.secureBoot.enable
      && lib.elem "tpm2-device=auto" c.boot.initrd.luks.devices.cryptroot.crypttabExtraOpts
      && c.services.borgmatic.enable
      && c.services.opensnitch.rules.borgmatic-ssh.operator.list != [ ]
      # a connection that dies has to end the run
      && lib.hasInfix "ServerAliveInterval" c.services.borgmatic.settings.ssh_command
      # it would delete the stopped containers of anyone using sudo podman
      && !c.virtualisation.podman.autoPrune.enable
      && c.services.opensnitch.rules.release-check.enabled;
    feat-laptop =
      c:
      c.services.fprintd.enable
      &&
        agentSocket c == [
          "$HOME/.ssh/agent.sock"
          "\${HOME}/.ssh/agent.sock"
        ]
      && !c.services.gnome.gcr-ssh-agent.enable
      && c.services.upower.enable
      && lib.elem "/var/lib/upower" (
        map (d: d.directory) c.preservation.preserveAt."/persist".directories
      )
      && c.services.resolved.settings.Resolve.DNSOverTLS == "yes"
      && c.services.resolved.settings.Resolve.FallbackDNS == ""
      && lib.elem "9.9.9.9#dns.quad9.net" c.services.resolved.settings.Resolve.DNS;
    feat-network =
      c:
      c.services.tailscale.enable
      && !c.services.opensnitch.enable
      && hasApp c "bitwarden-desktop"
      && lib.head (agentSocket c) == "$HOME/.bitwarden-ssh-agent.sock"
      && !c.services.gnome.gcr-ssh-agent.enable
      && c.services.resolved.enable
      && c.systemd.services ? controld-resolver;
    # Plasma's own agent is OpenSSH's, which leaves SSH_AUTH_SOCK to the login shell
    feat-nvidia-legacy =
      c:
      !c.hardware.nvidia.open
      && c.services.xserver.videoDrivers == [ "nvidia" ]
      && c.programs.ssh.startAgent
      && lib.head (agentSocket c) == null;
    feat-nvidia-open =
      c:
      c.hardware.nvidia.open
      && hasApp c "1password"
      && c.programs._1password-gui.polkitPolicyOwners == [ "alice" ]
      && lib.head (agentSocket c) == "$HOME/.1password/agent.sock"
      && !c.services.gnome.gcr-ssh-agent.enable;
    feat-pass =
      c:
      c.environment.sessionVariables.PASS_SSH_VAULT == "Work keys"
      && c.home-manager.users.alice.systemd.user.services ? proton-pass-ssh-agent
      && !c.programs.ssh.startAgent
      && c.services.resolved.settings.Resolve.DNS == [ "194.242.2.2#dns.mullvad.net" ];
    # a server with a desktop keeps it, and OpenSnitch, which has somewhere to ask
    feat-server =
      c:
      c.services.openssh.enable
      && lib.elem 22 c.networking.firewall.allowedTCPPorts
      && c.users.users.alice.openssh.authorizedKeys.keys != [ ]
      && !c.systemd.targets.suspend.enable
      && c.services.displayManager.gdm.enable
      && c.services.opensnitch.enable
      && c.boot.initrd.network.ssh.enable
      && c.boot.initrd.network.ssh.port == 2222
      # a path on /persist, which the boot loader appends; a store path would put the key in the store
      && c.boot.initrd.secrets == { "/etc/ssh/boot-key" = (import ../modules/_initrd-ssh-key.nix).boot; }
      && c.boot.loader.supportsInitrdSecrets
      && !(lib.any (lib.hasPrefix "/.initrd-secrets") (lib.attrNames c.boot.initrd.systemd.contents));
  };
  missing = lib.filter (name: !(expect.${name} (host name))) hosts;
  # with default deny, names don't resolve until someone at the desktop allows resolved
  unresolved = lib.filter (
    name:
    let
      c = host name;
    in
    c.services.resolved.enable
    && c.services.opensnitch.enable
    && !(c.services.opensnitch.rules.resolved-dns-over-tls.enabled or false)
  ) hosts;
  # the theme of a machine without a screen, which only a desktop shows
  themed = lib.filter (
    p:
    lib.any (name: lib.hasInfix name (p.name or "")) [
      "adw-gtk3"
      "catppuccin-cursors"
      "gnome-shell"
      "kde"
      "kvantum"
      "qt5ct"
      "qt6ct"
    ]
  ) (host "none-full").home-manager.users.alice.home.packages;
  # two agents that take over from OpenSSH's on Plasma, which a rebuild refuses to run next to it
  startsAgentWith =
    module:
    (config.flake.nixosConfigurations.feat-nvidia-legacy.extendModules { modules = [ module ]; })
    .config.programs.ssh.startAgent;
  refused =
    name: change:
    !(builtins.tryEval
      (config.flake.nixosConfigurations.${name}.extendModules {
        modules = [ { ephemeral.settings = lib.mapAttrs (_: lib.mkForce) change; } ];
      }).config.system.build.toplevel.drvPath
    ).success;
  # the TPM would give the key to anything booted with the PIN, so this has to stay refused
  tpmWithoutSecureBoot =
    (builtins.tryEval
      (config.flake.nixosConfigurations.feat-all.extendModules {
        modules = [ { ephemeral.settings.secureBoot = lib.mkForce false; } ];
      }).config.system.build.toplevel.drvPath
    ).success;
in
{
  ephemeral.hosts = lib.genAttrs hosts (name: {
    root = ../tests/${name};
    hardware = ../tests/hardware-configuration.nix;
  });

  perSystem =
    { pkgs, ... }:
    {
      checks.features-eval =
        assert lib.assertMsg (
          missing == [ ]
        ) "these hosts don't have the feature they switch on: ${toString missing}";
        assert lib.assertMsg (
          unresolved == [ ]
        ) "OpenSnitch has no rule for resolved on: ${toString unresolved}";
        assert lib.assertMsg (themed == [ ])
          "a machine without a desktop gets: ${toString (map (p: p.name) themed)}";
        assert lib.assertMsg (
          # a monotonic timer doesn't count time asleep
          (host "feat-laptop").systemd.user.timers.ephemeral-update-notify.timerConfig.OnCalendar == "daily"
        ) "the update check isn't on the calendar";
        assert lib.assertMsg (lib.hasInfix "-no-such-app isn't in the app catalog" (
          lib.concatStrings (host "feat-all").warnings
        )) "an unknown -name in apps.json gave no warning";
        assert lib.assertMsg (!tpmWithoutSecureBoot) "tpmUnlock without secureBoot was accepted";
        assert lib.assertMsg (refused "feat-server" {
          sshKeys = [ ];
        }) "a server without sshKeys was accepted";
        assert lib.assertMsg (
          !startsAgentWith { programs.gnupg.agent.enableSSHSupport = true; }
          && !startsAgentWith { services.gnome.gcr-ssh-agent.enable = true; }
        ) "Plasma starts OpenSSH's agent next to another one";
        assert lib.assertMsg (refused "feat-laptop" {
          sshAgentSocket = "";
        }) "sshAgent custom without a socket was accepted";
        assert lib.assertMsg (refused "none-full" {
          server = false;
        }) "desktop none without server was accepted";
        assert lib.assertMsg
          (
            let
              picked = (host "none-full").ephemeral.pickedApps;
            in
            lib.elem "htop" picked && !lib.elem "firefox" picked
          )
          "without a desktop, the terminal apps ticked by default should be picked, and the desktop ones not";
        pkgs.writeText "features-eval" (
          builtins.unsafeDiscardStringContext (
            lib.concatMapStrings (name: (host name).system.build.toplevel.drvPath + "\n") hosts
          )
        );
    };
}
