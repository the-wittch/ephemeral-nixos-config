let
  openvpn =
    { pkgs, ... }:
    {
      networking.networkmanager.plugins = [ pkgs.networkmanager-openvpn ];
    };
in
{
  # an app, ticked by default, everywhere ephemeral-apps offers it; these two have no such list
  flake.modules.nixos.minimal = openvpn;
  flake.modules.nixos.none = openvpn;

  flake.modules.nixos.base = {
    networking.networkmanager = {
      enable = true;
      # a different MAC address on each Wi-Fi network, the same one every time
      wifi.macAddress = "stable";
    };
    preservation.preserveAt."/persist".directories = [
      "/var/lib/NetworkManager"
      {
        directory = "/etc/NetworkManager/system-connections";
        mode = "0700";
      }
    ];

    networking.firewall.enable = true;

    services.resolved.settings.Resolve.LLMNR = "false";

    # BBR keeps throughput up on lossy links such as Wi-Fi, and wants fq to pace what it sends
    boot.kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
  };
}
