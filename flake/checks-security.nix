# Rules 4, 5 and 6 of ARCHITECTURE.md's Security section, checked on the evaluated machines
{ config, lib, ... }:
let
  # every machine in tests/, so a new desktop or feature is checked without being listed here;
  # nixos is whatever settings.json this clone has
  hosts = lib.remove "nixos" (lib.attrNames config.ephemeral.hosts);
  host = name: config.flake.nixosConfigurations.${name}.config;

  # Podman opens DNS on its own bridge so containers can resolve names; that bridge isn't
  # reachable from the network
  openOnInterfaces =
    interfaces:
    lib.attrNames (
      lib.filterAttrs (
        name: i:
        let
          ports = i.allowedTCPPorts ++ i.allowedUDPPorts;
          ranges = i.allowedTCPPortRanges ++ i.allowedUDPPortRanges;
        in
        # DNS over UDP and TCP, the second for answers too big for one packet
        !(lib.hasPrefix "podman" name && ranges == [ ] && lib.all (p: p == 53) ports)
        && (ports ++ ranges) != [ ]
      ) interfaces
    );

  exposure =
    name:
    let
      c = host name;
      fw = c.networking.firewall;
      ssh = c.services.openssh.settings;
      # a server opens SSH, keys only, and nothing else
      serverSsh =
        c.ephemeral.settings.server
        && !ssh.PasswordAuthentication
        && !ssh.KbdInteractiveAuthentication
        && ssh.PermitRootLogin == "no";
      tcp = if serverSsh then lib.remove 22 fw.allowedTCPPorts else fw.allowedTCPPorts;
    in
    lib.optional (!fw.enable) "the firewall is off"
    ++ lib.optional (
      tcp ++ fw.allowedUDPPorts ++ fw.allowedTCPPortRanges ++ fw.allowedUDPPortRanges != [ ]
    ) "ports are open: ${builtins.toJSON tcp} tcp, ${builtins.toJSON fw.allowedUDPPorts} udp"
    ++ lib.optional (
      openOnInterfaces fw.interfaces != [ ]
    ) "ports are open on ${toString (openOnInterfaces fw.interfaces)}"
    ++ lib.optional (c.services.openssh.enable && !serverSsh) "SSH is on"
    ++ lib.optional c.users.mutableUsers "users can be changed outside the config"
    ++ lib.optional (c.users.users.root.hashedPassword != "!") "root has a password"
    ++ lib.optional (
      c.ephemeral.settings.profile == "full"
      && c.ephemeral.settings.useOpenSnitch
      && c.ephemeral.settings.desktop != "none"
      && !c.services.opensnitch.enable
    ) "OpenSnitch is off";
  exposed = lib.concatMap (name: map (p: "${name}: ${p}") (exposure name)) hosts;

  # Every system service a file in modules/ defines a program for, as root, has to use
  # ephemeral.sandbox or at least what it promises. Found from where each definition comes from,
  # so a new service is checked without being listed here.
  everything = config.flake.nixosConfigurations.feat-all.extendModules {
    modules = [
      { ephemeral.pickedApps = lib.attrNames config.ephemeral.apps; }
      # the one feature feat-all doesn't have
      config.ephemeral.aspects.nixos.server
    ]
    ++ map (app: app.nixos) (lib.attrValues config.ephemeral.apps);
  };
  unsandboxed = {
    credential-secret-setup = "it bind-mounts the credential key into the running system";
    previous-root-cleanup = "it mounts the top of the btrfs and deletes a subvolume, which needs CAP_SYS_ADMIN";
    opensnitch-boot-guard = "it adds nftables rules to the system's network, so it can't have a private one; the rest of the sandbox applies";
    systemd-machine-id-commit = "systemd's own unit; persist.nix only points it at /persist, as preservation's first-boot setup does";
  };
  ours = lib.filter (
    d: lib.hasPrefix (toString ../modules) d.file
  ) everything.options.systemd.services.definitionsWithLocations;
  # what's in a mkIf, mkMerge or mkForce, at any depth; a mkIf that's off has nothing
  unwrap =
    v:
    lib.concatMap (x: if x._type or "" == "override" then unwrap x.content else [ x ]) (
      lib.modules.dischargeProperties v
    );
  # a list of functions isn't a service: attribute sets only
  has = attr: v: lib.any (x: lib.isAttrs x && x ? ${attr}) (unwrap v);
  startsSomething =
    s: has "script" s || lib.any (x: has "ExecStart" (x.serviceConfig or { })) (unwrap s);
  defined = lib.unique (
    lib.concatMap (d: lib.attrNames (lib.filterAttrs (_: startsSomething) d.value)) ours
  );
  sandboxed =
    name:
    let
      s = everything.config.systemd.services.${name}.serviceConfig;
    in
    (s.User or "root") != "root"
    || s.DynamicUser or false
    || (
      s.ProtectSystem or null == "strict"
      && s.ProtectHome or false
      && s.NoNewPrivileges or false
      && s.PrivateNetwork or false
      && s ? CapabilityBoundingSet
      && s ? SystemCallFilter
    );
  loose = lib.filter (name: !(unsandboxed ? ${name}) && !sandboxed name) defined;
  stale = lib.filter (name: !lib.elem name defined) (lib.attrNames unsandboxed);

  # What hardening.nix has to keep. Its values are the boot test's to check, on a running machine;
  # this is so taking one out is noticed, since that needs a changelog entry.
  hardening = {
    kernelParams = [
      "init_on_free"
      "iommu.strict"
      "page_alloc.shuffle"
      "slab_nomerge"
      "vsyscall"
      "debugfs"
    ];
    sysctls = [
      "dev.tty.ldisc_autoload"
      "fs.protected_fifos"
      "fs.protected_regular"
      "fs.suid_dumpable"
      "kernel.dmesg_restrict"
      "kernel.io_uring_disabled"
      "kernel.kptr_restrict"
      "kernel.unprivileged_bpf_disabled"
      "kernel.yama.ptrace_scope"
      "net.core.bpf_jit_harden"
      "net.ipv4.conf.all.accept_redirects"
      "net.ipv4.conf.all.accept_source_route"
      "net.ipv4.conf.all.secure_redirects"
      "net.ipv4.conf.all.send_redirects"
      "net.ipv4.conf.default.accept_redirects"
      "net.ipv4.conf.default.secure_redirects"
      "net.ipv4.conf.default.send_redirects"
      "net.ipv6.conf.all.accept_redirects"
      "net.ipv6.conf.all.accept_source_route"
      "net.ipv6.conf.default.accept_redirects"
    ];
    modules = [
      "dccp"
      "rds"
      "sctp"
      "tipc"
    ];
  };
  set = (import ../modules/hardening.nix).flake.modules.nixos.base;
  softened =
    lib.subtractLists (map (
      p: lib.head (lib.splitString "=" p)
    ) set.boot.kernelParams) hardening.kernelParams
    ++ lib.subtractLists (lib.attrNames set.boot.kernel.sysctl) hardening.sysctls
    ++ lib.subtractLists set.boot.blacklistedKernelModules hardening.modules
    # and what a machine is built with is what the file says
    ++ lib.concatMap (
      name:
      map (key: "${key} on ${name}") (
        lib.filter (key: (host name).boot.kernel.sysctl.${key} != set.boot.kernel.sysctl.${key}) (
          lib.attrNames set.boot.kernel.sysctl
        )
        ++ lib.subtractLists (host name).boot.kernelParams set.boot.kernelParams
      )
    ) hosts;
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks.exposure-eval =
        assert lib.assertMsg (
          exposed == [ ]
        ) "machines with something exposed:\n${lib.concatStringsSep "\n" exposed}";
        assert lib.assertMsg (
          softened == [ ]
        ) "kernel hardening that's gone or changed: ${lib.concatStringsSep ", " softened}";
        pkgs.writeText "exposure-eval" (lib.concatStringsSep "\n" hosts);

      checks.sandbox-eval =
        # the detection itself has to work, or this check passes on nothing
        assert lib.assertMsg (lib.all (n: lib.elem n defined) [
          "root-reset-check"
          "controld-resolver"
          # each behind a mkIf
          "previous-root-cleanup"
          "initrd-ssh-host-key"
          "snapper-persist-setup"
        ]) "sandbox-eval found only: ${toString defined}";
        assert lib.assertMsg (loose == [ ]) ''
          root services from modules/ without the sandbox: ${toString loose}
          Use config.ephemeral.sandbox, or add the service to unsandboxed in flake/checks-security.nix with the reason.'';
        assert lib.assertMsg (stale == [ ]) "unsandboxed lists services that are gone: ${toString stale}";
        pkgs.writeText "sandbox-eval" (lib.concatStringsSep "\n" defined);
    };
}
