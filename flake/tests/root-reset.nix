# The reset with every step of it failing or cut off, and from every state that leaves behind. The
# disk test boots the real one; this runs its script a few hundred times on a scratch disk.
{
  config,
  inputs,
  lib,
  ...
}:
let
  nixos = config.ephemeral.aspects.nixos;
  machines = map (n: "disk${toString n}") (lib.range 1 4);
in
{
  perSystem =
    { pkgs, ... }:
    let
      reset =
        keepPreviousRoot:
        pkgs.writeShellScript "root-reset"
          (inputs.nixpkgs.lib.nixosSystem {
            modules = [
              nixos.base
              {
                nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
                ephemeral = {
                  inherit keepPreviousRoot;
                  settings = {
                    username = "alice";
                    diskDevice = "/dev/vda";
                  };
                };
                preservation.preserveAt."/persist" = {
                  directories = [ "/var/lib/carry" ];
                  files = [ "/var/lib/carry.conf" ];
                };
              }
            ];
          }).config.boot.initrd.systemd.services.rollback.script;
    in
    {
      # one machine would take over 10 minutes, so four share it
      checks.root-reset = pkgs.testers.runNixOSTest {
        name = "root-reset";
        globalTimeout = 1200;
        nodes = lib.genAttrs machines (_: {
          virtualisation.emptyDiskImages = [ 256 ];
          boot.supportedFilesystems.btrfs = true;
          environment.systemPackages = [ pkgs.python3Minimal ];
        });
        testScript = ''
          from datetime import timedelta

          start_all()
          machines = [${lib.concatStringsSep ", " machines}]
          for i, vm in enumerate(machines):
              vm.wait_for_unit("multi-user.target")
              vm.succeed(
                  f"(SHARD='{i} of {len(machines)}' KEEP=${reset true} WIPE=${reset false} DISK=/dev/vdb"
                  " bash ${./_root-reset.sh} >/tmp/log 2>&1; echo $? >/tmp/status.new; mv /tmp/status.new /tmp/status) >&2 &"
              )
          failed = []
          for vm in machines:
              vm.wait_for_file("/tmp/status", timeout=timedelta(seconds=1000))
              print(vm.succeed("cat /tmp/log"))
              if vm.succeed("cat /tmp/status").strip() != "0":
                  failed.append(vm.name)
          assert not failed, f"see the FAILED lines above, from {failed}"
        '';
      };
    };
}
