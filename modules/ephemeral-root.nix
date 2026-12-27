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
      # -R also deletes the subvolumes nested inside, at any depth, but a read-only one with another
      # inside stops it. Anyone can make one in /var/tmp, and it would stop every reset. Their names
      # are anyone's too, so this walks the folders, which doesn't follow links, and doesn't read
      # btrfs's list, where a name can pass for another line.
      deleteRoot = ''
        delete_root() {
          local paths path i
          btrfs subvolume delete -R "$1" && return
          shopt -s globstar dotglob nullglob
          paths=("$1"/**/)
          shopt -u globstar dotglob nullglob
          # 500 at a time, as one stat for each folder takes minutes on a big /
          for ((i = 0; i < ''${#paths[@]}; i += 500)); do
            while IFS= read -r -d "" path; do
              # a subvolume's top folder is always inode 256
              if [[ $path == 256/* && ! -L ''${path:4:-1} ]]; then
                btrfs property set -f -ts "''${path#*/}" ro false
              fi
            done < <(stat --printf '%i/%n\0' "''${paths[@]:i:500}")
          done
          btrfs subvolume delete -R "$1"
        }
      '';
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

            # A reset by an older release, cut off half-way, could leave no root and the last one at
            # root-prev. Put it back first, so there's a root to boot whatever fails below.
            if [[ ! -e /btrfs_tmp/root ]]; then
              for left in root-prev root-new; do
                if [[ -e /btrfs_tmp/$left ]]; then
                  mv -T "/btrfs_tmp/$left" /btrfs_tmp/root
                  break
                fi
              done
            fi

            if [[ ! -e /btrfs_tmp/root-blank ]]; then
              echo "ERROR: root-blank subvolume missing" >&2
              exit 1
            fi

            ${deleteRoot}
            # The old root isn't touched until the new one is ready, and they trade places in one
            # step, so a failure or a power cut anywhere leaves a root to boot; root-reset-check then
            # reports it if it wasn't reset. The boot before last's root goes at every boot, whether
            # it's kept or not. It goes first, so a full disk can't keep it: btrfs frees its space in
            # the background, by the next boot if not in time for this one.
            for left in root-prev root-new; do
              if [[ -e /btrfs_tmp/$left ]]; then
                delete_root "/btrfs_tmp/$left"
              fi
            done
            btrfs subvolume snapshot /btrfs_tmp/root-blank /btrfs_tmp/root-new
            cat /proc/sys/kernel/random/boot_id > /btrfs_tmp/root-new/.root-reset

            # A path kept since the last boot is still empty on /persist, as the rebuild left it, and
            # what was written there until the reboot is in the old root. Copy it across before the
            # old root goes, so keeping a path keeps what's in it. Only into an empty or missing
            # place, so nothing on /persist is ever overwritten. It gets its name once all of it is on
            # the disk, so a copy that was cut off starts again. After a failed one the old root
            # stays, with what's in it, and the boot goes on without a reset. The copy is made beside
            # its place, as a rename can't leave a subvolume, and an empty subvolume, made by hand to
            # leave a folder out of the snapshots, stays one: the copy is one too and trades places.
            carry_over() {
              local old=/btrfs_tmp/root$2 new=/btrfs_tmp/persist$2 staging trade=
              staging=$(dirname "$new")/.carry-over
              if [[ -e $staging || -L $staging ]]; then
                rm -rf "$staging"
              fi
              if [[ $1 == d ]]; then
                [[ -d $old && ! -L $old && -n $(ls -A "$old") ]] || return 0
                if [[ -e $new || -L $new ]]; then
                  [[ -d $new && ! -L $new && -z $(ls -A "$new") ]] || return 0
                fi
              else
                [[ -f $old && ! -L $old && -s $old ]] || return 0
                if [[ -e $new || -L $new ]]; then
                  [[ -f $new && ! -L $new && ! -s $new ]] || return 0
                fi
              fi
              if [[ -d $new && $(stat -c %i "$new") == 256 ]]; then
                trade=1
              fi
              if mkdir -p "$(dirname "$new")" && mkdir -m 0700 "$staging" &&
                { [[ -z $trade ]] || btrfs subvolume snapshot "$new" "$staging/copy"; } &&
                cp -a --reflink=auto -T "$old" "$staging/copy" && sync -f "$staging" &&
                mv -T ''${trade:+--exchange} --no-copy "$staging/copy" "$new"; then
                rm -rf "$staging"
                echo "$2 is newly kept; what was in it is now on /persist"
              else
                echo "$2 is newly kept, but what was in it couldn't be copied to /persist, so / isn't reset at this boot" >&2
                rm -rf "$staging"
                return 1
              fi
            }
            if [[ -e /btrfs_tmp/root && -d /btrfs_tmp/persist ]]; then
              copied=1
              ${lib.concatMapStrings (c: "${c} || copied=\n") carryOver}
              [[ -n $copied ]] || exit 1
            fi

            if [[ -e /btrfs_tmp/root ]]; then
              # the new root takes the name the old one gets, so the trade is the last step
              mv -T /btrfs_tmp/root-new /btrfs_tmp/root-prev
              mv -T --exchange /btrfs_tmp/root-prev /btrfs_tmp/root
              ${
                if keepPrevious then
                  ''
                    # /run goes with the boot into the system, where the cleanup looks for it
                    mkdir -p /run/ephemeral
                    touch /run/ephemeral/previous-root
                  ''
                else
                  "delete_root /btrfs_tmp/root-prev"
              }
            else
              mv -T /btrfs_tmp/root-new /btrfs_tmp/root
            fi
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
            ${deleteRoot}
            read -r up _ </proc/uptime
            ((''${up%.*} >= MAX_AGE)) || exit 0
            top=$(mktemp -d)
            mount -o subvolid=5 /dev/mapper/cryptroot "$top"
            if [[ -e $top/root-prev ]]; then
              delete_root "$top/root-prev"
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
