{
  flake.modules.nixos.base =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      rollback = config.boot.initrd.systemd.services.rollback;
      keepPrevious = config.ephemeral.keepPreviousRoot;
      kept = config.preservation.preserveAt."/persist";
      # the home folders are kept from the install on, and far too big to look through here
      outsideHome = p: p != "/home" && !lib.hasPrefix "/home/" p;
      carryOver =
        map (d: "carry_over d ${lib.escapeShellArg d.directory}") (
          lib.filter (d: outsideHome d.directory) kept.directories
        )
        ++ map (f: "carry_over f ${lib.escapeShellArg f.file}") (
          lib.filter (f: outsideHome f.file) kept.files
        );
    in
    {
      options.ephemeral.keepPreviousRoot = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Keep the previous boot's / until the next boot, and never more than a day, so a file
          that should have been kept can still be copied out with `ephemeral doctor previous`.
          With false, / is deleted at every boot, as before 6.10.0.
        '';
      };

      config = {
        boot.initrd.systemd.services.rollback = {
          description = "Rollback Btrfs root to blank snapshot";
          wantedBy = [ "initrd.target" ];
          after = [ "systemd-cryptsetup@cryptroot.service" ];
          before = [ "sysroot.mount" ];
          unitConfig.DefaultDependencies = "no";
          serviceConfig.Type = "oneshot";
          script = ''
            set -euo pipefail
            mkdir -p /btrfs_tmp
            mount -o subvolid=5 /dev/mapper/cryptroot /btrfs_tmp
            trap 'umount /btrfs_tmp' EXIT

            if [[ ! -e /btrfs_tmp/root-blank ]]; then
              echo "ERROR: root-blank subvolume missing" >&2
              exit 1
            fi

            # The new root is ready before the old one goes, so a failure at any step still leaves a
            # root to boot; root-reset-check then reports that it wasn't reset. -R also deletes the
            # subvolumes nested inside, at any depth.
            if [[ -e /btrfs_tmp/root-new ]]; then
              btrfs subvolume delete -R /btrfs_tmp/root-new
            fi
            btrfs subvolume snapshot /btrfs_tmp/root-blank /btrfs_tmp/root-new
            cat /proc/sys/kernel/random/boot_id > /btrfs_tmp/root-new/.root-reset

            # A path kept since the last boot is still empty on /persist, as the rebuild left it, and
            # what was written there until the reboot is in the old root. Copy it across before the
            # old root goes, so keeping a path keeps what's in it. Only into an empty or missing
            # place, so nothing on /persist is ever overwritten. A failed copy is reported and the
            # boot goes on, as it would have without it.
            carry_over() {
              local old=/btrfs_tmp/root$2 new=/btrfs_tmp/persist$2 from to
              if [[ $1 == d ]]; then
                [[ -d $old && ! -L $old && -n $(ls -A "$old") ]] || return 0
                if [[ -e $new || -L $new ]]; then
                  [[ -d $new && ! -L $new && -z $(ls -A "$new") ]] || return 0
                  from=$old/. to=$new/
                else
                  from=$old to=$new
                fi
              else
                [[ -f $old && ! -L $old && -s $old ]] || return 0
                if [[ -e $new || -L $new ]]; then
                  [[ -f $new && ! -L $new && ! -s $new ]] || return 0
                fi
                from=$old to=$new
              fi
              if mkdir -p "$(dirname "$new")" && cp -a --reflink=auto "$from" "$to"; then
                echo "$2 is newly kept; what was in it is now on /persist"
              else
                echo "$2 is newly kept, but what was in it couldn't be copied to /persist" >&2
              fi
            }
            if [[ -e /btrfs_tmp/root && -d /btrfs_tmp/persist ]]; then
              :
              ${lib.concatMapStrings (c: "${c} || true\n") carryOver}
            fi

            # the boot before last's root goes at every boot, whether it's kept or not
            if [[ -e /btrfs_tmp/root-prev ]]; then
              btrfs subvolume delete -R /btrfs_tmp/root-prev
            fi
            if [[ -e /btrfs_tmp/root ]]; then
              ${
                if keepPrevious then
                  ''
                    mv /btrfs_tmp/root /btrfs_tmp/root-prev
                    # /run goes with the boot into the system, where the cleanup looks for it
                    mkdir -p /run/ephemeral
                    touch /run/ephemeral/previous-root
                  ''
                else
                  "btrfs subvolume delete -R /btrfs_tmp/root"
              }
            fi
            mv /btrfs_tmp/root-new /btrfs_tmp/root
          '';
        };

        # Not sandboxed: it mounts the top of the btrfs and deletes a subvolume, which needs
        # CAP_SYS_ADMIN. /proc/uptime counts time asleep too. The calendar timer fires again after a
        # resume, where a monotonic one would wait for an hour awake.
        systemd.services.previous-root-cleanup = lib.mkIf (rollback.enable && keepPrevious) {
          description = "Delete the previous boot's / once it's a day old";
          unitConfig.ConditionPathExists = "/run/ephemeral/previous-root";
          path = with pkgs; [
            btrfs-progs
            util-linux
          ];
          # seconds since boot; the disk test lowers it, as setting the clock doesn't age a boot
          environment.MAX_AGE = "86400";
          serviceConfig = {
            Type = "oneshot";
            PrivateMounts = true;
            PrivateNetwork = true;
            ProtectHome = true;
            NoNewPrivileges = true;
          };
          script = ''
            read -r up _ </proc/uptime
            ((''${up%.*} >= MAX_AGE)) || exit 0
            top=$(mktemp -d)
            mount -o subvolid=5 /dev/mapper/cryptroot "$top"
            if [[ -e $top/root-prev ]]; then
              btrfs subvolume delete -R "$top/root-prev"
            fi
            umount "$top"
            rm /run/ephemeral/previous-root
          '';
        };
        systemd.timers.previous-root-cleanup = lib.mkIf (rollback.enable && keepPrevious) {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "5min";
            OnCalendar = "hourly";
          };
        };

        # a failed rollback doesn't stop the boot, so report it here
        systemd.services.root-reset-check = {
          inherit (config.boot.initrd.systemd.services.rollback) enable;
          description = "Check that / was reset on this boot";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = config.ephemeral.sandbox // {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          # the reset writes the marker, so a missing one means it hasn't worked since this was installed
          script = ''
            if [[ ! -e /.root-reset ]]; then
              echo "/ has no reset marker, so it wasn't reset at this boot and isn't ephemeral now. See journalctl -b -u rollback." >&2
              exit 1
            fi
            if [[ $(</.root-reset) != "$(</proc/sys/kernel/random/boot_id)" ]]; then
              echo "/ was not reset on this boot, so it isn't ephemeral now. See journalctl -b -u rollback." >&2
              exit 1
            fi
          '';
        };
      };
    };
}
