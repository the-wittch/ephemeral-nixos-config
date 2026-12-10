{
  flake.modules.nixos.base =
    { config, lib, ... }:
    let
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

          if [[ -e /btrfs_tmp/root ]]; then
            btrfs subvolume delete -R /btrfs_tmp/root
          fi
          mv /btrfs_tmp/root-new /btrfs_tmp/root
        '';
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
}
