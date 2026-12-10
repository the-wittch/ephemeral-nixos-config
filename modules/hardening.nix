{
  flake.modules.nixos.base = {
    # also blocks hibernation
    security.protectKernelImage = true;

    # keeps Thunderbolt and USB4 devices to their own memory
    boot.kernelParams = [
      "intel_iommu=on"
      "iommu.passthrough=0"
      "iommu.strict=1"
      # init_on_alloc and a random kernel stack offset are already the kernel's defaults
      "init_on_free=1"
      "slab_nomerge"
      "page_alloc.shuffle=1"
      "vsyscall=none"
      "debugfs=off"
    ];

    boot.kernel.sysctl = {
      "kernel.kptr_restrict" = 2;
      "kernel.dmesg_restrict" = 1;
      "kernel.unprivileged_bpf_disabled" = 1;
      "net.core.bpf_jit_harden" = 2;
      # io_uring has been one of the kernel's largest sources of privilege escalation bugs. 1 keeps
      # it for root only; other programs get EPERM and fall back to ordinary reads and writes.
      "kernel.io_uring_disabled" = 1;
      "kernel.yama.ptrace_scope" = 1;
      "fs.suid_dumpable" = 0;
      "fs.protected_fifos" = 2;
      "fs.protected_regular" = 2;
      "dev.tty.ldisc_autoload" = 0;
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.secure_redirects" = 0;
      "net.ipv4.conf.default.secure_redirects" = 0;
      "net.ipv6.conf.all.accept_redirects" = 0;
      "net.ipv6.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;
      "net.ipv4.conf.all.accept_source_route" = 0;
      "net.ipv6.conf.all.accept_source_route" = 0;
    };

    boot.blacklistedKernelModules = [
      "dccp"
      "sctp"
      "rds"
      "tipc"
    ];
  };
}
