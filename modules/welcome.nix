{
  # once, at the first graphical login, on every desktop and both profiles
  flake.modules.nixos.graphical =
    { pkgs, ... }:
    {
      systemd.user.services.ephemeral-welcome = {
        description = "Say where to start, once";
        wantedBy = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        unitConfig.ConditionPathExists = "!%S/ephemeral/welcomed";
        serviceConfig.Type = "oneshot";
        path = [
          pkgs.glib
          pkgs.libnotify
        ];
        # marked only once the notification was shown, so a desktop still starting gets it next
        # time. The shell that shows notifications can come up well after the session (Noctalia
        # on niri and Umbriel), so wait for it rather than a fixed time.
        script = ''
          gdbus wait --session --timeout 60 org.freedesktop.Notifications || exit 0
          notify-send --app-name="Ephemeral Nix" "Welcome to Ephemeral Nix" \
            "ephemeral lists the commands, and ephemeral apps adds apps. / is wiped at every boot; your home folder is kept."
          mkdir -p "$STATE_DIRECTORY"
          touch "$STATE_DIRECTORY/welcomed"
        '';
        serviceConfig.StateDirectory = "ephemeral";
      };
    };
}
