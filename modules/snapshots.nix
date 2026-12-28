{
  flake.modules.nixos.full =
    { config, pkgs, ... }:
    {
      services.snapper = {
        persistentTimer = true;
        configs.persist = {
          SUBVOLUME = "/persist";
          FSTYPE = "btrfs";
          TIMELINE_CREATE = true;
          TIMELINE_CLEANUP = true;
          TIMELINE_LIMIT_HOURLY = 24;
          TIMELINE_LIMIT_DAILY = 7;
          TIMELINE_LIMIT_WEEKLY = 4;
          TIMELINE_LIMIT_MONTHLY = 0;
          TIMELINE_LIMIT_YEARLY = 0;
        };
      };

      # a subvolume, so snapshots don't contain each other. Not a tmpfiles v line: that makes a
      # subvolume only when / is one, so where / is in memory, as in the VM tests, it makes a folder.
      # root only: old snapshots hold old hashes and keys
      systemd.services.snapper-persist-setup = {
        description = "Create the snapper subvolume on /persist";
        wantedBy = [ "multi-user.target" ];
        before = [
          "snapper-timeline.service"
          "snapper-cleanup.service"
        ];
        path = [ pkgs.btrfs-progs ];
        serviceConfig = config.ephemeral.sandbox // {
          Type = "oneshot";
          RemainAfterExit = true;
          ReadWritePaths = [ "/persist" ];
        };
        # a subvolume's root is always inode 256, which stat can see without any capabilities
        script = ''
          if [[ $(stat -c %i /persist/.snapshots 2>/dev/null) != 256 ]]; then
            btrfs subvolume create /persist/.snapshots
          fi
          chmod 750 /persist/.snapshots
        '';
      };

      systemd.services.snapper-timeline = {
        requires = [ "snapper-persist-setup.service" ];
        after = [ "snapper-persist-setup.service" ];
      };
      systemd.services.snapper-cleanup = {
        requires = [ "snapper-persist-setup.service" ];
        after = [ "snapper-persist-setup.service" ];
      };
    };

  # for the panel on niri and Umbriel, and the app on GNOME and Plasma
  flake.modules.nixos.snapshot-dates =
    { config, pkgs, ... }:
    {
      # The snapshots are root's alone, but when they were taken isn't secret: this writes how many
      # there are and when the newest is from, for the desktop, which warns when they've
      # stopped. The boot time is there so a machine just switched on, whose newest snapshot is
      # from before, isn't taken for one whose snapper broke.
      # On a timer of its own: snapper-timeline returns before the snapshot exists, so running after
      # it would miss the newest one.
      systemd.timers.snapshot-dates = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitActiveSec = "15min";
        };
      };
      systemd.services.snapshot-dates = {
        description = "Write when the /persist snapshots were taken, for the desktop";
        after = [ "snapper-persist-setup.service" ];
        path = [ pkgs.gnused ];
        serviceConfig = config.ephemeral.sandbox // {
          Type = "oneshot";
          RuntimeDirectory = "ephemeral-snapshots";
          RuntimeDirectoryMode = "0755";
          RuntimeDirectoryPreserve = true;
          UMask = "0022";
        };
        script = ''
          count=0 last=0
          for info in /persist/.snapshots/[0-9]*/info.xml; do
            [[ -e $info ]] || continue
            count=$((count + 1))
            # snapper writes the date in UTC
            taken=$(sed -n 's:.*<date>\(.*\)</date>.*:\1:p' "$info")
            [[ -n $taken ]] || continue
            when=$(date -u -d "$taken" +%s 2>/dev/null) || continue
            if ((when > last)); then
              last=$when
            fi
          done
          booted=$(sed -n 's/^btime //p' /proc/stat)
          printf '{"version":1,"count":%d,"last":%d,"booted":%d}\n' "$count" "$last" "$booted" \
            >/run/ephemeral-snapshots/snapshots.json.new
          mv /run/ephemeral-snapshots/snapshots.json.new /run/ephemeral-snapshots/snapshots.json
        '';
      };
    };
}
