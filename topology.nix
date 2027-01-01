{ lib, ... }:
let
  vmIps = import ./hosts/mireo/vm-ips.nix;
in
{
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
    # Jellyfin runs on the mireo host (not auto-detected either).
    jellyfin = {
      name = "Jellyfin";
      info = "10.8.0.1:8096 (via Caddy jellyfin.home.arpa)";
    };
  };

  # --- CUPS VM: manual service (no extractor) ---
  nodes.cups = {
    deviceType = "nixos";
    services.cups = {
      name = "CUPS";
      info = "Lexmark MX410de · ${vmIps.cups}:631";
    };
  };

  # --- SSH keys VM ---
  nodes.sshkeys = {
    deviceType = "nixos";
    services.sshkeys = {
      name = "SSH Public Keys";
      info = "${vmIps.sshkeys}:80";
    };
  };

  # --- Uptime Kuma VM: manual service (uptime-kuma is not auto-detected) ---
  nodes.uptime-kuma = {
    deviceType = "nixos";
    services.uptime-kuma = {
      name = "Uptime Kuma";
      info = "${vmIps.uptime-kuma}:3001 (via Caddy uptime-kuma.home.arpa)";
    };
  };

  # --- NTP VM: manual service (chrony is not auto-detected) ---
  nodes.ntp = {
    deviceType = "nixos";
    services.ntp = {
      name = "chrony NTP";
      info = "${vmIps.ntp}:123/udp (via DHCP option 42)";
    };
  };

  # --- OpenClaw agent microVM: manual service ---
  nodes.openclaw = {
    deviceType = "nixos";
    services.openclaw = {
      name = "OpenClaw agent";
      info = "${vmIps.openclaw} · gateway :18789 · host Ollama (GTX 1070)";
    };
  };

  # --- nanobot agent microVM: manual service ---
  nodes.nanobot = {
    deviceType = "nixos";
    services.nanobot = {
      name = "nanobot agent";
      info = "${vmIps.nanobot} · WebUI :8765 · host Ollama (GTX 1070)";
    };
  };

  # --- Mail VM: manual service (Stalwart is not auto-detected) ---
  nodes.mail = {
    deviceType = "nixos";
    services.mail = {
      name = "Mail (Stalwart)";
      info = "${vmIps.mail} · 25/465/587/993 via gelbetasse VPS front";
    };
  };
}
