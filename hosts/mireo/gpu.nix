# Host GPU stack for mireo (GTX 1070, Pascal/GP104 at 01:00.0):
# proprietary NVIDIA driver for host Ollama (CUDA sm_61) and VFIO
# passthrough to a gaming guest. All consumers cannot hold the
# device at once, so `gpu-switch gaming|ollama|windows` swaps the PCI
# driver binding and starts the matching unit (ollama.service,
# microvm@gaming.service, or the windows-gaming libvirt domain).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  gpuDevice = "0000:01:00.0";
  audioDevice = "0000:01:00.1";
  gpuSwitch = pkgs.writeShellScriptBin "gpu-switch" ''
    set -eu
    export PATH="${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.kmod
        config.systemd.package
      ]
    }:$PATH"
    mode=''${1:-}
    case "$mode" in
      gaming|ollama|windows) ;;
      *) echo "usage: gpu-switch gaming|ollama|windows" >&2; exit 2 ;;
    esac
    if [ "$(id -u)" != "0" ]; then
      exec ${pkgs.sudo}/bin/sudo "$0" "$@"
    fi
    GPU=${gpuDevice}
    AUDIO=${audioDevice}

    bind_device() {
      dev=$1; driver=$2
      cur=""
      if [ -L "/sys/bus/pci/devices/$dev/driver" ]; then
        cur=$(basename "$(readlink "/sys/bus/pci/devices/$dev/driver")")
      fi
      if [ "$cur" = "$driver" ]; then return 0; fi
      if [ -n "$cur" ] && [ -w "/sys/bus/pci/drivers/$cur/unbind" ]; then
        echo "$dev" > "/sys/bus/pci/drivers/$cur/unbind"
      fi
      # driver_override steers this bind without vfio-pci new_id entries.
      echo "$driver" > "/sys/bus/pci/devices/$dev/driver_override"
      echo "$dev" > "/sys/bus/pci/drivers/$driver/bind"
      echo "gpu-switch: $dev -> $driver"
    }

    virsh() { LC_ALL=C ${pkgs.libvirt}/bin/virsh -c qemu:///system "$@"; }

    windows_active() {
      virsh list --state-running --state-paused --name 2>/dev/null | grep -qx windows-gaming
    }

    # Graceful domain shutdown before the GPU is rebound; destroy only
    # after a 120s grace period (Windows shutdown can hang on updates).
    # Returns non-zero when the domain is (still) active or libvirt is
    # unreachable — callers must not rebind the GPU in that case.
    stop_windows_domain() {
      virsh list --all --name >/dev/null 2>&1 || {
        echo "gpu-switch: libvirt nicht erreichbar — windows-gaming-Zustand unklar, breche ab" >&2
        return 1
      }
      virsh list --all --name | grep -qx windows-gaming || return 0
      windows_active || return 0
      if [ "$(virsh domstate windows-gaming)" = "paused" ]; then
        virsh resume windows-gaming >/dev/null 2>&1 || true
      fi
      virsh shutdown windows-gaming || true
      i=0
      while [ $i -lt 60 ]; do
        windows_active || return 0
        i=$((i + 1))
        sleep 2
      done
      echo "gpu-switch: windows-gaming did not shut down in 120s — destroying" >&2
      virsh destroy windows-gaming || true
      i=0
      while [ $i -lt 15 ]; do
        windows_active || return 0
        i=$((i + 1))
        sleep 2
      done
      echo "gpu-switch: windows-gaming ist nach destroy noch aktiv — abbrechen statt GPU umzubinden" >&2
      return 1
    }

    # Right after a switch (before reboot) modprobe still resolves via
    # the booted system's module dir and misses newly added modules;
    # fall back to loading them from the current system in dep order.
    load_nvidia_modules() {
      if ! modprobe nvidia nvidia_modeset nvidia_uvm snd_hda_intel 2>/dev/null; then
        kdir=/run/current-system/kernel-modules/lib/modules/$(uname -r)/kernel/drivers/video
        for m in nvidia nvidia-modeset nvidia-drm nvidia-uvm; do
          insmod "$kdir/$m.ko.xz" 2>/dev/null || insmod "$kdir/$m.ko" 2>/dev/null || true
        done
        modprobe snd_hda_intel 2>/dev/null || true
        grep -qw nvidia /proc/modules
      fi
    }

    # Best-effort return of the GPU to host Ollama after a failed start.
    rollback_to_ollama() {
      echo "gpu-switch: rolling GPU back to Ollama" >&2
      load_nvidia_modules || echo "gpu-switch: WARN nvidia modules not loaded after rollback" >&2
      bind_device $GPU nvidia || echo "gpu-switch: WARN GPU rebind to nvidia failed" >&2
      bind_device $AUDIO snd_hda_intel || echo "gpu-switch: WARN audio rebind failed" >&2
      systemctl restart ollama.service || echo "gpu-switch: WARN ollama restart failed" >&2
    }

    if [ "$mode" = gaming ]; then
      ls /sys/kernel/iommu_groups/*/devices/$GPU >/dev/null 2>&1 || {
        echo "gpu-switch: $GPU ist in keiner IOMMU-Gruppe (intel_iommu=on deklariert; Reboot noetig)" >&2
        exit 1
      }
      systemctl stop ollama.service || true
      stop_windows_domain
      modprobe vfio_pci || {
        echo "gpu-switch: vfio_pci laden fehlgeschlagen — Ollama wieder starten" >&2
        systemctl restart ollama.service || true
        exit 1
      }
      bind_device $GPU vfio-pci
      bind_device $AUDIO vfio-pci
      if ! systemctl start microvm@gaming.service; then
        echo "gpu-switch: gaming VM start fehlgeschlagen — rollback" >&2
        rollback_to_ollama
        exit 1
      fi
      echo "gpu-switch: gaming VM laeuft, Ollama gestoppt"
    elif [ "$mode" = windows ]; then
      ls /sys/kernel/iommu_groups/*/devices/$GPU >/dev/null 2>&1 || {
        echo "gpu-switch: $GPU ist in keiner IOMMU-Gruppe (intel_iommu=on deklariert; Reboot noetig)" >&2
        exit 1
      }
      if [ ! -s /var/lib/libvirt/isos/Win11.iso ]; then
        echo "gpu-switch: /var/lib/libvirt/isos/Win11.iso fehlt — erst verifizierte ISO ablegen (Wiki: dienste/gaming)" >&2
        exit 1
      fi
      virsh dominfo windows-gaming >/dev/null 2>&1 || {
        echo "gpu-switch: windows-gaming-Domain nicht definiert (oder libvirt down) — erst: systemctl start windows-gaming-provision.service" >&2
        exit 1
      }
      if windows_active; then
        echo "gpu-switch: windows-gaming laeuft bereits — nichts zu tun"
        exit 0
      fi
      systemctl stop ollama.service || true
      systemctl stop microvm@gaming.service || true
      modprobe vfio_pci || {
        echo "gpu-switch: vfio_pci laden fehlgeschlagen — Ollama wieder starten" >&2
        systemctl restart ollama.service || true
        exit 1
      }
      bind_device $GPU vfio-pci
      bind_device $AUDIO vfio-pci
      if ! virsh start windows-gaming; then
        echo "gpu-switch: Domain-Start fehlgeschlagen — rollback" >&2
        rollback_to_ollama
        exit 1
      fi
      echo "gpu-switch: Windows-Gaming-VM laeuft, Ollama gestoppt"
    else
      stop_windows_domain
      systemctl stop microvm@gaming.service || true
      load_nvidia_modules
      bind_device $GPU nvidia
      bind_device $AUDIO snd_hda_intel
      systemctl restart ollama.service
      echo "gpu-switch: Ollama laeuft auf der GPU, gaming VM gestoppt"
    fi
  '';
in
{
  # VFIO passthrough needs the Intel IOMMU (currently off on mireo:
  # no IOMMU groups at boot). iommu=pt keeps DMA in passthrough mode.
  boot.kernelParams = [
    "intel_iommu=on"
    "iommu=pt"
  ];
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
  boot.kernelModules = [
    "vfio_pci"
    "vfio_iommu_type1"
    "vfio"
  ];
  # microVM QEMU (user microvm) must open /dev/vfio/<group> (0600 root by
  # kernel default). Without group+rule the gaming VM dies in a restart
  # loop with "Could not open '/dev/vfio/2': Permission denied" (live
  # 2026-12-17). Libvirt domains run QEMU as root and never hit this.
  users.groups.vfio = { };
  users.users.microvm.extraGroups = [ "vfio" ];
  services.udev.extraRules = ''
    KERNEL=="vfio/[0-9]*", GROUP="vfio", MODE="0660"
  '';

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

  environment.systemPackages = [ gpuSwitch ];
}
