# Security fixes reach a machine only when someone runs ephemeral update, so the desktop says
# when a newer release is out, once per release. One request to GitHub a day; it installs
# nothing. systemctl --user mask ephemeral-update-notify.timer turns it off.
{
  flake.modules.nixos.graphical = { pkgs, ... }: {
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
        # a monotonic timer stops while the machine sleeps, so on a laptop a day could take four
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
    };
    # the check gives up after 5 seconds, long before anyone answers OpenSnitch's prompt
    services.opensnitch.rules.release-check = {
      name = "release-check";
      enabled = true;
      action = "allow";
      duration = "always";
      operator = {
        type = "list";
        operand = "list";
        list = [
          {
            type = "simple";
            sensitive = false;
            operand = "process.path";
            data = "${pkgs.curl}/bin/curl";
          }
          {
            type = "simple";
            sensitive = false;
            operand = "dest.host";
            data = "api.github.com";
          }
          # curl can also send things there, so only this one request
          {
            type = "regexp";
            sensitive = false;
            operand = "process.command";
            data = "^[^ ]*curl -fsS --max-time 5 https://api[.]github[.]com/repos/[^/ ]+/[^/ ]+/releases/latest$";
          }
        ];
      };
    };
  };
}
