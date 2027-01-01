# Mopidy music server (host module for mireo).
#
# Backends: local files (/data/Music), Jellyfin server, streams/radio.
# Plays to the USB audio interface (Behringer Xenyx 302USB = TI PCM2902,
# USB 08bb:2902) via direct ALSA (GStreamer alsasink) — no VM, no
# PipeWire, no GPU. Control: MPD protocol :6600 (LAN; M.A.L.P.,
# mpc/ncmpcpp) + Iris web client behind Caddy (music.home.arpa).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.mopidy;
  # Jellyfin runs directly on mireo (host service, no microVM).
  jellyfinUnits = lib.optional (config.services.jellyfin.enable or false) "jellyfin.service";
in
{
  options.lucy.services.mopidy = {
    enable = lib.mkEnableOption "Mopidy music server (MPD + Iris web UI)";
    mpdHost = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "10.8.0.1";
      description = "LAN address the MPD protocol binds to (never 0.0.0.0).";
    };
    mpdPort = lib.mkOption {
      type = lib.types.port;
      default = 6600;
      description = "MPD control port (firewall opens the same port).";
    };
    musicDirectory = lib.mkOption {
      type = lib.types.path;
      default = "/data/Jellyfin/Music";
      description = "Local music directory scanned by mopidy-local.";
    };
    alsaDevice = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "hw:CARD=CODEC,DEV=0";
      description = "ALSA device for direct hardware output (stable card name, see aplay -L).";
    };
    jellyfinHost = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "10.8.0.1:8096";
      description = "host:port of the Jellyfin server on the mireo host.";
    };
    jellyfinUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "mopidy";
      description = "Jellyfin user mopidy authenticates as (password via sops template).";
    };
  };

  config = lib.mkIf cfg.enable {
    # ALSA devices are root:audio by default; mopidy joins audio via the
    # upstream module. Stable device name (no cardN guessing): verify with
    # `aplay -L` on the host, adjust lucy.services.mopidy.alsaDevice.
    users.users.mopidy.extraGroups = [ "audio" ];
    boot.kernelModules = [ "snd-usb-audio" ];
    # MPD control port (the Iris HTTP UI stays on loopback behind Caddy).
    networking.firewall.allowedTCPPorts = [ cfg.mpdPort ];

    services.mopidy = {
      enable = true;
      extensionPackages = with pkgs; [
        mopidy-mpd
        mopidy-local
        mopidy-jellyfin
        mopidy-somafm
        mopidy-iris
      ];
      settings = {
        mpd.hostname = cfg.mpdHost;
        mpd.port = cfg.mpdPort;
        http.hostname = "127.0.0.1";
        http.port = 6680;
        audio.output = "alsasink device=${cfg.alsaDevice}";
        local.media_dir = cfg.musicDirectory;
        jellyfin.hostname = cfg.jellyfinHost;
        jellyfin.username = cfg.jellyfinUser;
        # Password comes from sops (extraConfigFiles below), never the store.
      };
      # Jellyfin credentials: rendered by sops-nix, applied after the main
      # config (later files win). Key must exist in hosts/mireo/secrets.yaml
      # or activation fails — see data/hosts/mireo/services.nix.
      extraConfigFiles = [ config.sops.templates."mopidy/jellyfin".path ];
    };

    # Mopidy can start before Jellyfin is ready; its backend otherwise
    # gives up permanently after a few connection attempts.
    systemd.services.mopidy = {
      after = [ "network-online.target" ] ++ jellyfinUnits;
      wants = [ "network-online.target" ] ++ jellyfinUnits;
      preStart = ''
        ${pkgs.curl}/bin/curl --fail --silent --show-error \
          --connect-timeout 2 --max-time 3 \
          --retry 30 --retry-delay 2 --retry-all-errors --retry-max-time 90 \
          --output /dev/null ${lib.escapeShellArg "http://${cfg.jellyfinHost}/health"}
      '';
      serviceConfig.TimeoutStartSec = "120s";
    };

    # Mopidy scans local files on demand (`mopidy local scan` / mpc update);
    # the unit exists for manual runs, no timer (library changes rarely).
    systemd.tmpfiles.rules = [
      "d ${cfg.musicDirectory} 0755 lucy users - -"
    ];

    sops.templates."mopidy/jellyfin" = {
      content = ''
        [jellyfin]
        password = ${config.sops.placeholder."mopidy/jellyfin-password"}
      '';
    };
  };
}
