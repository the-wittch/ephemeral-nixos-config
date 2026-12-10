# Security fixes reach a machine only when someone runs ephemeral update, so the desktop says
# when a newer release is out, once per release. One request to GitHub a day; it installs
# nothing. systemctl --user mask ephemeral-update-notify.timer turns it off.
{
  flake.modules.nixos.graphical = {
    systemd.user.services.ephemeral-update-notify = {
      description = "Say when a newer Ephemeral Nix release is out";
      # it needs the session's bus for the notification
      after = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "/run/current-system/sw/bin/ephemeral-update --notify";
      };
    };
    systemd.user.timers.ephemeral-update-notify = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnStartupSec = "10min";
        OnUnitActiveSec = "1d";
        RandomizedDelaySec = "1h";
      };
    };
  };
}
