# The reset with every step of it failing or cut off, and from every state that leaves behind. The
# disk test boots the real one; this runs its script a few hundred times on a scratch disk.
{ config, inputs, ... }:
let
  nixos = config.ephemeral.aspects.nixos;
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
      checks.root-reset = pkgs.testers.runNixOSTest {
        name = "root-reset";
        globalTimeout = 1200;
        nodes.machine = {
          virtualisation.emptyDiskImages = [ 256 ];
          boot.supportedFilesystems.btrfs = true;
          environment.systemPackages = [ pkgs.python3Minimal ];
        };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          status, out = machine.execute(
              "KEEP=${reset true} WIPE=${reset false} DISK=/dev/vdb bash ${./_root-reset.sh} 2>&1", timeout=None
          )
          print(out)
          assert status == 0, "see the FAILED lines above"
        '';
      };
    };
}
