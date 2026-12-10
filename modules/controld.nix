let
  inherit (import ./settings/_rules.nix) controldResolver;
in
{
  flake.modules.nixos.controld =
    { config, lib, ... }:
    let
      # Over DNS over TLS, Control D only learns a device's name from the server name it's asked
      # for, as <resolver id>-<name>; its names take letters, digits and dashes
      client = lib.replaceStrings [ "_" ] [ "-" ] config.ephemeral.settings.hostname;
    in
    {
      services.resolved.enable = true;

      systemd.tmpfiles.rules = [ "z /persist/etc/controld-resolver 0600 root root -" ];

      systemd.services.controld-resolver = {
        description = "Write Control D config for systemd-resolved";
        requiredBy = [ "systemd-resolved.service" ];
        # resolved starts before sysinit.target; default deps would cycle
        unitConfig.DefaultDependencies = false;
        after = [ "local-fs.target" ];
        before = [
          "systemd-resolved.service"
          "shutdown.target"
        ];
        conflicts = [ "shutdown.target" ];
        serviceConfig = config.ephemeral.sandbox // {
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "systemd/resolved.conf.d";
          RuntimeDirectoryPreserve = "yes";
          CapabilityBoundingSet = [ "CAP_CHOWN" ];
        };
        script = ''
          set -euo pipefail
          if [[ ! -f /persist/etc/controld-resolver ]]; then
            echo "missing /persist/etc/controld-resolver" >&2
            exit 1
          fi
          id=$(tr -d '[:space:]' < /persist/etc/controld-resolver)
          if [[ ! $id =~ ^${controldResolver}$ ]]; then
            echo "bad id in /persist/etc/controld-resolver" >&2
            exit 1
          fi
          install -d -m 755 /run/systemd/resolved.conf.d
          conf=/run/systemd/resolved.conf.d/controld.conf
          (
            umask 077
            cat > "$conf.tmp" <<EOF
          [Resolve]
          DNS=76.76.2.22#''${id}-${client}.dns.controld.com 2606:1a40::22#''${id}-${client}.dns.controld.com
          FallbackDNS=
          Domains=~.
          DNSOverTLS=yes
          EOF
          )
          chown root:systemd-resolve "$conf.tmp"
          chmod 640 "$conf.tmp"
          mv -f "$conf.tmp" "$conf"
        '';
      };
    };
}
