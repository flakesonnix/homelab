{ lib, ... }: {
  # --- Internet gateway ---
  nodes.internet = {
    name = "Internet";
    deviceType = "internet";
    icon = "devices.cloud";
  };

  # --- Mireo: extra services not auto-detected ---
  nodes.mireo.deviceType = lib.mkForce "router";
  nodes.mireo.services = {
    nfs = {
      name = "NFS";
      info = "/data → 10.8.0.0/24";
    };
  };

  # --- CUPS VM: manual service (no extractor) ---
  nodes.cups = {
    deviceType = "nixos";
    services.cups = {
      name = "CUPS";
      info = "Epson ET-2860 · 10.8.0.6:631";
    };
  };

  # --- SSH keys VM ---
  nodes.sshkeys = {
    deviceType = "nixos";
    services.sshkeys = {
      name = "SSH Public Keys";
      info = "10.8.0.7:80";
    };
  };

  # --- Uptime Kuma VM: manual service (uptime-kuma is not auto-detected) ---
  nodes.uptime-kuma = {
    deviceType = "nixos";
    services.uptime-kuma = {
      name = "Uptime Kuma";
      info = "10.8.0.9:3001 (via Caddy uptime-kuma.home.arpa)";
    };
  };

  # --- Jellyfin VM: manual service (jellyfin is not auto-detected) ---
  nodes.jellyfin = {
    deviceType = "nixos";
    services.jellyfin = {
      name = "Jellyfin";
      info = "10.8.0.10:8096 (via Caddy jellyfin.home.arpa)";
    };
  };

  # --- NTP VM: manual service (chrony is not auto-detected) ---
  nodes.ntp = {
    deviceType = "nixos";
    services.ntp = {
      name = "chrony NTP";
      info = "10.8.0.11:123/udp (via DHCP option 42)";
    };
  };

  # --- Linux gaming microVM: manual service ---
  nodes.gaming = {
    deviceType = "nixos";
    services.gaming = {
      name = "Gaming VM (Linux)";
      info = "GTX 1070 VFIO · 10.8.0.38 · Sunshine/Steam";
    };
  };

  # --- Windows gaming VM: libvirt domain, not nix-topology-detected ---
  nodes.windows-gaming = {
    deviceType = "nixos";
    services.windows-gaming = {
      name = "Windows 11 Gaming (libvirt)";
      info = "GTX 1070 VFIO · 10.8.0.40 · Sunshine";
    };
  };
}
