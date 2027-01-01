{
  lib,
  pkgs,
  ...
}:
{
  # --- sops-nix secrets (Key via `nix run .#setup-sops` nach /etc/sops/age/keys.txt) ---
  lucy.secrets = {
    enable = true;
    sopsFile = ../../../hosts/p53/secrets.yaml;
  };

  # Lucy's local password for soju local auth (formerly her LLDAP
  # password; sops key unchanged, only the secret name is new).
  sops.secrets."halloy/sso-password" = {
    sopsFile = ../../../hosts/mireo/secrets.yaml;
    key = "lldap/users/lucy";
    owner = "lucy";
    mode = "0400";
  };

  # Täglicher XMLTV-Guide für Jellyfin auf mireo (Host-Dienst, iptv-org/epg
  # host-seitig gebaut, per SSH geschoben). API-Token liegt in
  # hosts/p53/secrets.yaml (jellyfin/epg-api-token), Key auf mireo als
  # `epg-setup` angelegt (root via lucy.base.sshKey; mireo-Host-Key in
  # known_hosts nötig).
  sops.secrets."jellyfin/epg-api-token" = { };
  services.epg-refresh = {
    enable = true;
    apiTokenFile = "/run/secrets/jellyfin/epg-api-token";
    # Local grab/ssh user + Jellyfin host on mireo (nixhearth module
    # requires these explicitly; no homelab defaults there).
    user = "lucy";
    epgHost = "mireo.home.arpa";
    remoteUser = "root";
    remoteGroup = "jellyfin";
    jellyfinUrl = "http://jellyfin.home.arpa:8096";
    m3uPaths = "/data/Jellyfin/TV/tvsd.m3u /data/Jellyfin/TV/tvhd.m3u";
    requiredChannels = [
      "RTL.de"
      "ProSieben.de"
      "VOX.de"
      "ZDF.de"
      "DasErste.de"
    ];
  };

  # System runtime for the existing Home Manager Flatpak/Flathub configuration.
  services.flatpak.enable = true;

  # Tailnet access via the shared module; the auth key is a sops secret.
  lucy.tailscale = {
    enable = true;
    authKeySecret = "tailscale/auth-key";
  };

  # Cachix Deploy pulls new generations from the meow binary cache.
  # /etc/cachix-agent.token must contain CACHIX_AGENT_TOKEN=... (sops).
  services.cachix-agent = {
    enable = true;
    credentialsFile = "/run/secrets/cachix/agent-token";
  };
  sops.secrets."cachix/agent-token" = { };

  # Shared Hydra queue-runner gRPC token (value also in mireo's
  # secrets.yaml; consumed by services.hydra-builder on this host).
  sops.secrets."devops/hydra-builder-token" = {
    owner = "hydra-builder";
    mode = "0400";
  };

  hq.audio.streamTo = "";

  # Scraped by the grafana microvm on mireo (10.8.0.2). The exporter
  # alone is not enough: p53's firewall drops :9100, so accept scrapes
  # from the grafana guest only (same rule as microvm-base.nix).
  services.prometheus.exporters.node.enable = true;
  # No ip6tables line: p53's IPv6 firewall is disabled (no nixos-fw
  # chain there), and the scrape target is the IPv4 address anyway.
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -p tcp -s 10.8.0.2 --dport 9100 -j nixos-fw-accept
  '';

  services.ollama = {
    enable = true;
    package = (pkgs.ollama-cuda.override { cudaArches = [ "sm_75" ]; }).overrideAttrs (old: {
      # Nixpkgs' Ollama 0.32.3 strips the CUDA major from the merged store path.
      env = old.env // {
        CUDA_PATH = "${old.env.CUDA_PATH}-${lib.versions.major pkgs.cudaPackages.cuda_cudart.version}";
      };
      # Its nested CMake bypasses the setup hook's array flags and needs one root.
      preBuild = ''
        export CUDAToolkit_ROOT="$CUDA_PATH"
      ''
      + old.preBuild;
    });
  };

  programs.noisetorch.enable = true;

  # opencode-webui: OpenCode-Sessions vom p53 im Browser anzeigen und
  # von anderen Homelab-Geräten aus in eine Session weiterprompten
  # (http://p53:4097 bzw. http://10.8.0.176:4097). Token:
  # ~/.config/opencode-webui/token (auto-generiert beim ersten Start).
  lucy.services.opencode-webui.enable = true;
}
