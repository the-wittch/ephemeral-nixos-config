{
  ephemeral.apps = {
    rocm-opencl = {
      label = "ROCm OpenCL";
      category = "System";
      description = "OpenCL on AMD graphics for apps that compute on the GPU";
      package = "clinfo";
      nixos.hardware.amdgpu.opencl.enable = true;
    };
    profile-sync-daemon = {
      label = "Profile-sync-daemon";
      category = "System";
      description = "keeps browser profiles in RAM and copies them back to disk";
      warn = "a crash or power cut loses up to 10 minutes of browser history and open tabs";
      nixos.services.psd = {
        enable = true;
        resyncTimer = "10min";
      };
    };
    ananicy-cpp = {
      label = "ananicy-cpp";
      category = "System";
      description = "sets CPU and IO priority per app using CachyOS rules";
      nixos =
        { pkgs, ... }:
        {
          services.ananicy = {
            enable = true;
            package = pkgs.ananicy-cpp;
            rulesProvider = pkgs.ananicy-rules-cachyos;
          };
        };
    };
    scx-lavd = {
      label = "LAVD scheduler";
      category = "System";
      description = "CachyOS's sched-ext CPU scheduler for laptops and games: favours what you're using; scxctl switches or stops it";
      nixos.services.scx-loader = {
        enable = true;
        config.default_sched = "scx_lavd";
      };
    };
    bpftune = {
      label = "bpftune";
      category = "System";
      description = "tunes network and memory settings as the load changes";
      nixos.services.bpftune.enable = true;
    };
  };
}
