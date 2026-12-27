# Host GPU stack for mireo (GTX 1070, Pascal/GP104 at 01:00.0):
# proprietary NVIDIA driver for host Ollama (CUDA sm_61), permanently.
# The VFIO time-share with gaming guests (gpu-switch gaming|windows)
# was dropped 2026-12-23 together with both gaming VMs — the GPU now
# exclusively serves LLM inference for the nanobot + openclaw
# guests (and LAN clients), so no driver rebinding, IOMMU params, or
# vfio groups remain.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  boot.blacklistedKernelModules = [ "nouveau" ];
  # Load the driver in the initrd (like p53): udev's modalias load races
  # Ollama's GPU discovery at boot and Ollama then stays on CPU until
  # restarted (verified live: discovery 00:06:21, module loaded 00:06:23).
  boot.initrd.kernelModules = [
    "nvidia"
    "nvidia_modeset"
    "nvidia_uvm"
    "nvidia_drm"
  ];

  hardware.graphics.enable = true;
  # Headless server without X, but the nixpkgs NVIDIA module only pulls
  # the kernel modules (and udev rules) in when "nvidia" is listed as a
  # video driver — without it the GPU stays unbound and Ollama is CPU-only
  # (verified live on mireo after the first deploy).
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    open = false;
    powerManagement.enable = false;
    # Legacy 580 is the last branch supporting Pascal (GP104).
    package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
  };

  # Host-side Ollama on the GTX 1070. CUDA 13 dropped Pascal, so the last
  # supporting toolkit (12.9, sm_61) is pinned explicitly. Same CUDA_PATH
  # workaround as on p53 (data/hosts/p53/services.nix): nixpkgs strips the
  # CUDA major from the merged store path and the nested CMake needs a
  # single toolkit root.
  services.ollama = {
    enable = true;
    host = "0.0.0.0";
    port = 11434;
    openFirewall = false;
    package =
      (pkgs.ollama-cuda.override {
        cudaPackages = pkgs.cudaPackages_12_9;
        cudaArches = [ "sm_61" ];
      }).overrideAttrs
        (old: {
          env = old.env // {
            CUDA_PATH = "${old.env.CUDA_PATH}-${lib.versions.major pkgs.cudaPackages_12_9.cuda_cudart.version}";
          };
          preBuild = ''
            export CUDAToolkit_ROOT="$CUDA_PATH"
          ''
          + old.preBuild;
        });
  };
  # LAN-only (br0): the WAN side of mireo stays closed for the API.
  networking.firewall.interfaces.br0.allowedTCPPorts = [ 11434 ];
}
