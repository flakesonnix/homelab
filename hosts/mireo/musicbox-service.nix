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

  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.user == "musicbox" &&
          action.lookup("unit") == "musicbox-player.service" &&
          action.lookup("verb") == "restart") {
        return polkit.Result.YES;
      }
    });
  '';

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
          # Gentle correction for a stereo pair of Polk T15 bookshelf speakers:
          # lift the bass shelf (they roll off around 60 Hz), tame boxy
          # lower mids, and add a little presence. All bands stay below 4 kHz
          # so the graph is valid even for low-sample-rate sources. Applied
          # identically to both channels via the ALSA/Behringer output.
          "--af=lavfi=[lowshelf=f=70:w=1:g=3,equalizer=f=250:t=q:w=1.2:g=-1.5,equalizer=f=3000:t=q:w=1.2:g=1.5]"
        ]
        ++ audioArgs
      );
    };
  };

  systemd.services.musicbox-web = {
    description = "Musicbox web controller";
    wantedBy = [ "multi-user.target" ];
    wants = [ "musicbox-player.service" ];
    after = [ "musicbox-player.service" ];
    path = [
      pkgs.yt-dlp
      pkgs.systemd
    ];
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
