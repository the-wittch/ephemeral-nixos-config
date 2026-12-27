{ lib, ... }:
let
  # Through the loader a rebuild uses, reading nothing from what it gives, as a rebuild may not
  # read a setting that's off
  accepts =
    args:
    (builtins.tryEval (
      builtins.seq (import ../modules/settings/_load.nix ({ inherit lib; } // args)) true
    )).success;
  check =
    settings:
    accepts {
      flakeRoot = ../tests/gnome-full;
      fromSettings = settings;
    };
  load = root: accepts { flakeRoot = root; };

  ok = {
    username = "alice";
  };
  # several of these end up in shell scripts or paths, so each has to stay refused
  refused = {
    "an unknown desktop" = ok // {
      desktop = "kde";
    };
    "a username with capitals" = ok // {
      username = "Alice";
    };
    "a hostname starting with a hyphen" = ok // {
      hostname = "-laptop";
    };
    "a hostname with a dot" = ok // {
      hostname = "my.laptop";
    };
    "no username" = { };
    "a disk path with .." = ok // {
      diskDevice = "/dev/../etc/passwd";
    };
    "a disk outside /dev" = ok // {
      diskDevice = "/tmp/disk";
    };
    "a swap size that isn't a size" = ok // {
      swapSize = "16 G";
    };
    "a disk outside /dev, on the small install" = ok // {
      profile = "minimal";
      diskDevice = "/tmp/disk";
    };
    "a swap size that's a number" = ok // {
      swapSize = 16;
    };
    "a yes or no in quotes" = ok // {
      flatpakUpdates = "no";
    };
    "a vault name with $" = ok // {
      passSshVault = "x$(reboot)";
    };
    "a vault name with a quote" = ok // {
      passSshVault = "a\"b";
    };
    "an unknown SSH agent" = ok // {
      sshAgent = "keepassxc";
    };
    "an SSH agent's socket with shell characters" = ok // {
      sshAgentSocket = "~/a$(reboot).sock";
    };
    "an SSH agent's socket that isn't a whole path" = ok // {
      sshAgentSocket = "agent.sock";
    };
    "the Proton Pass agent the old way, in quotes" = ok // {
      usePassSshAgent = "true";
    };
    "a locale that isn't UTF-8" = ok // {
      locale = "de_DE";
    };
    "a keyboard layout with spaces" = ok // {
      keyboardLayout = "us de";
    };
    "an unknown DNS provider" = ok // {
      encryptedDns = "google";
    };
    "Control D the old way, next to another DNS" = ok // {
      useControlD = true;
      encryptedDns = "quad9";
    };
    "Control D the old way, in quotes" = ok // {
      useControlD = "true";
    };
    "a DNS server without a name to check its certificate against" = ok // {
      customDns = [ "194.242.2.2" ];
    };
    "a DNS server address with shell characters" = ok // {
      customDns = [ "1.2.3.4;reboot#dns.example.com" ];
    };
    "a DNS server name with a space" = ok // {
      customDns = [ "1.2.3.4#dns example.com" ];
    };
    "an SSH key with a shell character in its comment" = ok // {
      sshKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFake me$(reboot)" ];
    };
    "an SSH key of an unknown type" = ok // {
      sshKeys = [ "ssh-dss AAAAB3NzaC1kc3MAAACBAP" ];
    };
    "a setting that doesn't exist" = ok // {
      desktpo = "gnome";
    };
  };
  accepted =
    check ok
    && check (
      ok
      // {
        keyboardLayout = "latam,de";
        keyboardVariant = ",T3";
        diskDevice = "/dev/disk/by-id/nvme-x";
        sshKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeTestKey alice@laptop" ];
        encryptedDns = "custom";
        customDns = [
          "194.242.2.2#dns.mullvad.net"
          "2a07:e340::2#dns.mullvad.net"
        ];
      }
    );
  wronglyAccepted = lib.attrNames (lib.filterAttrs (_: check) refused);
  loaded =
    root:
    import ../modules/settings/_load.nix {
      inherit lib;
      flakeRoot = root;
    };
  # What a settings.json from before 7.0.0 has, and the DNS it goes on using
  oldDns = [
    {
      given.useControlD = true;
      dns = "controld";
    }
    {
      given = {
        useControlD = true;
        encryptedDns = "none";
      };
      dns = "controld";
    }
    {
      given.useControlD = false;
      dns = "none";
    }
    {
      given = {
        useControlD = false;
        encryptedDns = "quad9";
      };
      dns = "quad9";
    }
    # false is what the installer wrote, so it doesn't turn off what someone set since
    {
      given = {
        useControlD = false;
        encryptedDns = "controld";
      };
      dns = "controld";
    }
    # Control D did nothing on the small install, so the other DNS was in use
    {
      given = {
        useControlD = true;
        encryptedDns = "quad9";
        profile = "minimal";
      };
      dns = "quad9";
    }
    {
      given = {
        useControlD = true;
        profile = "minimal";
      };
      dns = "controld";
    }
  ];
  from =
    given:
    import ../modules/settings/_load.nix {
      inherit lib;
      flakeRoot = ../tests/gnome-full;
      fromSettings = ok // given;
    };
  dnsMoved = lib.filter (case: (from case.given).encryptedDns != case.dns) oldDns;
  # and the same for the SSH agent of one from before 7.2.0
  oldAgent = [
    {
      given.usePassSshAgent = true;
      agent = "proton-pass";
    }
    {
      given.usePassSshAgent = false;
      agent = "desktop";
    }
    {
      given = {
        usePassSshAgent = false;
        sshAgent = "proton-pass";
      };
      agent = "proton-pass";
    }
    {
      given = {
        usePassSshAgent = true;
        sshAgent = "bitwarden";
      };
      agent = "bitwarden";
    }
  ];
  agentMoved = lib.filter (
    case:
    let
      settings = from case.given;
    in
    settings.sshAgent != case.agent || settings.usePassSshAgent != (case.agent == "proton-pass")
  ) oldAgent;
  # settings.from-pass.json says nothing here that settings.json doesn't, or that it never could
  passLeftover = loaded ../tests/pass-leftover;
  # and with usePassSettings off it was never read
  passOff = import ../modules/settings/_load.nix {
    inherit lib;
    flakeRoot = ../tests/pass-lost;
    fromSettings = ok;
  };
  loaderAccepts = lib.filter load [
    ../tests/reject-legacy
    ../tests/reject-controld
    # it has a hostname that would be gone
    ../tests/pass-lost
  ];
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks.settings-reject =
        assert lib.assertMsg accepted "valid settings were refused";
        assert lib.assertMsg (wronglyAccepted == [ ])
          "these settings are accepted but have to be refused: ${lib.concatStringsSep ", " wronglyAccepted}";
        assert lib.assertMsg (loaderAccepts == [ ]) "the loader accepted ${toString loaderAccepts}";
        assert lib.assertMsg (
          passLeftover.useOpenSnitch
          && passLeftover.hostname == "box"
          && passLeftover.encryptedDns == "controld"
          && passOff.hostname == "nixos"
        ) "settings.from-pass.json is still read";
        assert lib.assertMsg (
          dnsMoved == [ ]
        ) "settings from before 7.0.0 get another DNS: ${builtins.toJSON dnsMoved}";
        assert lib.assertMsg (
          agentMoved == [ ]
        ) "settings from before 7.2.0 get another SSH agent: ${builtins.toJSON agentMoved}";
        pkgs.runCommand "settings-reject" { } "touch $out";
    };
}
