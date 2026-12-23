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

  # --- NanoClaw agent microVM: manual service ---
  nodes.nanoclaw = {
    deviceType = "nixos";
    services.nanoclaw = {
      name = "NanoClaw agent";
      info = "10.8.0.38 · Docker agents · Mullvad egress · host Ollama";
    };
  };

  # --- nanobot agent microVM: manual service ---
  nodes.nanobot = {
    deviceType = "nixos";
    services.nanobot = {
      name = "nanobot agent";
      info = "10.8.0.39 · WebUI :8765 · host Ollama (GTX 1070)";
    };
  };
}
