# The clock, with NTS: plain NTP can be answered by anyone on the network, and a clock set wrong
# makes expired certificates look valid and TOTP codes fail. In chrony's default mode the plain
# servers only count when they agree with the NTS ones, so a network that blocks NTS's port 4460
# leaves the clock to the hardware clock until the next network, rather than to plain NTP.
{
  flake.modules.nixos.base =
    { config, ... }:
    {
      services.chrony = {
        enable = true;
        enableNTS = true;
        servers = [
          "time.cloudflare.com"
          "nts.netnod.se"
          "ptbtime1.ptb.de"
        ];
        extraConfig = ''
          pool 2.nixos.pool.ntp.org iburst
        '';
      };

      # the drift and the NTS cookies, so a boot doesn't start from nothing
      preservation.preserveAt."/persist".directories = [
        {
          directory = "/var/lib/chrony";
          user = "chrony";
          group = "chrony";
          mode = "0750";
        }
      ];

      # opensnitch denies by default
      services.opensnitch.rules.chronyd = {
        name = "chronyd";
        enabled = true;
        action = "allow";
        duration = "always";
        operator = {
          type = "simple";
          sensitive = false;
          operand = "process.path";
          data = "${config.services.chrony.package}/bin/chronyd";
        };
      };
    };
}
