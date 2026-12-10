# batteryChargeLimit: the kernel stops charging at that percentage where the firmware allows it.
# Written whenever a battery appears, so it holds after a resume or a firmware reset, with no
# daemon. ephemeral-doctor checks that the battery took it.
{
  flake.modules.nixos.pc =
    { config, lib, ... }:
    let
      limit = config.ephemeral.settings.batteryChargeLimit;
    in
    lib.mkIf (limit != null) {
      services.udev.extraRules = ''
        SUBSYSTEM=="power_supply", ATTR{type}=="Battery", TEST=="charge_control_end_threshold", ATTR{charge_control_end_threshold}="${toString limit}"
      '';
      environment.etc."ephemeral/battery-charge-limit".text = "${toString limit}\n";
    };
}
