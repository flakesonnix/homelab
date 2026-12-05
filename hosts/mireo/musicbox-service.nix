{
  audioArgs ? [
    "--ao=alsa"
    "--audio-device=alsa/plughw:CARD=CODEC,DEV=0"
  ],
}:
{
  lib,
  pkgs,
  utils,
  ...
}:
{
  users.groups.musicbox = { };
  users.users.musicbox = {
    isSystemUser = true;
    group = "musicbox";
    extraGroups = [ "audio" ];
  };

  systemd.services.musicbox-player = {
    description = "Musicbox mpv audio player";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "sound.target"
    ];
    wants = [ "network-online.target" ];
    path = [
      pkgs.yt-dlp
      pkgs.deno
    ];
    # The unprivileged service has no writable home; use its private /tmp.
    environment = {
      HOME = "/tmp";
      XDG_CACHE_HOME = "/tmp/cache";
      DENO_DIR = "/tmp/deno";
    };
    serviceConfig = {
      User = "musicbox";
      Group = "musicbox";
      RuntimeDirectory = "musicbox";
      RuntimeDirectoryMode = "0700";
      Restart = "always";
      RestartSec = "5s";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ExecStart = utils.escapeSystemdExecArgs (
        [
          (lib.getExe pkgs.mpv)
          "--no-config"
          "--idle=yes"
          "--no-video"
          "--input-ipc-server=/run/musicbox/mpv.sock"
          "--script-opts=ytdl_hook-try_ytdl_first=yes"
          "--ytdl-format=bestaudio/best"
          "--ytdl-raw-options=no-cache-dir="
          "--volume=70"
          "--volume-max=100"
        ]
        ++ audioArgs
      );
    };
  };

  systemd.services.musicbox-web = {
    description = "Musicbox web controller";
    wantedBy = [ "multi-user.target" ];
    requires = [ "musicbox-player.service" ];
    after = [ "musicbox-player.service" ];
    path = [ pkgs.yt-dlp ];
    serviceConfig = {
      User = "musicbox";
      Group = "musicbox";
      Restart = "on-failure";
      RestartSec = "5s";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ExecStart = utils.escapeSystemdExecArgs [
        (lib.getExe pkgs.python3)
        "${../../scripts/musicbox.py}"
        "--socket"
        "/run/musicbox/mpv.sock"
        "--html"
        "${../../scripts/musicbox.html}"
      ];
    };
  };
}
