{
  audioArgs ? [
    "--ao=alsa"
    "--audio-device=alsa/plughw:CARD=CODEC,DEV=0"
  ],
  liveHtml ? ../../scripts/musicbox-live.html,
}:
{
  lib,
  pkgs,
  utils,
  ...
}:
let
  # Single source for the EQ gains: the player gets them via --af below, the
  # web controller via --eq-defaults (so /api/status never lies after a player
  # restart). The band templates themselves are mirrored in scripts/musicbox.py
  # EQ_BANDS, which rebuilds this graph at runtime; tests pin both sides.
  eqGains = {
    bass = 3;
    mids = -1.5;
    presence = 1.5;
  };
  # @meter label is load-bearing: without it mpv exposes no af-metadata/* for
  # astats, and the Live UI would have no real level meter.
  eqAf = "@meter:lavfi=[lowshelf=f=70:w=1:g=${toString eqGains.bass},equalizer=f=250:t=q:w=1.2:g=${toString eqGains.mids},equalizer=f=3000:t=q:w=1.2:g=${toString eqGains.presence},astats=metadata=1:reset=1]";
  eqDefaultsArg = lib.concatStringsSep "," (
    lib.mapAttrsToList (name: gain: "${name}=${toString gain}") eqGains
  );
in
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
          # astats last: meters the EQ'd signal for the Live UI (af-metadata/meter).
          "--af=${eqAf}"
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
      # Queue state lives here; in the microVM this is the persistent
      # musicbox-data volume (musicbox-microvm.nix), on a plain NixOS host
      # just the guest root disk. StateDirectory keeps it writable under
      # ProtectSystem=strict.
      StateDirectory = "musicbox";
      ExecStart = utils.escapeSystemdExecArgs [
        (lib.getExe pkgs.python3)
        "${../../scripts/musicbox.py}"
        "--socket"
        "/run/musicbox/mpv.sock"
        "--html"
        "${../../scripts/musicbox.html}"
        "--live-html"
        "${liveHtml}"
        "--eq-defaults=${eqDefaultsArg}"
        "--state-file=/var/lib/musicbox/queue.json"
        # Optional user-exported bandcamp cookie (line 1) + user-agent (line 2);
        # absent/invalid simply means cookie-less fetches, as before.
        "--bandcamp-cookie-file=/var/lib/musicbox/bandcamp-cookie.txt"
      ];
    };
  };
}
