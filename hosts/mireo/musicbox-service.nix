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
  # Single source for the default EQ state (Soundcraft-Ui-style HPF + 4
  # parametric peak bands; the Polk T15 correction): the player gets the
  # lavfi graph via --af below, the web controller the same state as JSON
  # via --eq-defaults (so /api/status never lies after a player restart).
  # Graph construction is mirrored in scripts/musicbox.py eq_lavfi/_rta_graph,
  # which rebuilds it at runtime; tests pin both sides. The graph ends in a
  # 32-input amerge (audible stereo pair + 31 one-octave RTA taps analysed
  # by the one astats; channels 3..33 feed the Live UI spectrum).
  eqState = {
    enabled = true;
    hpf = {
      enabled = false;
      freq = 20;
    };
    bands = [
      {
        freq = 70;
        gain = 3;
        q = 1.2;
      }
      {
        freq = 250;
        gain = -1.5;
        q = 1.2;
      }
      {
        freq = 3000;
        gain = 1.5;
        q = 1.2;
      }
      {
        freq = 10000;
        gain = 0;
        q = 1.2;
      }
    ];
  };
  # 31 ISO 1/3-octave RTA centres, 20 Hz..20 kHz (mirrors RTA_FREQS in py).
  rtaFreqs = [
    20
    25
    32
    40
    50
    63
    80
    100
    126
    159
    200
    252
    317
    399
    502
    632
    796
    1002
    1262
    1589
    2000
    2518
    3170
    3991
    5024
    6325
    7962
    10024
    12619
    15887
    20000
  ];
  rtaTaps = lib.concatMapStrings (i: "[t${toString i}]") (lib.range 0 30);
  rtaOuts = lib.concatMapStrings (i: "[t${toString i}o]") (lib.range 0 30);
  rtaBranches = lib.concatStringsSep "" (
    lib.imap0 (
      i: freq:
      "[t${toString i}]aformat=channel_layouts=mono,bandpass=f=${toString freq}:width_type=o:w=1[t${toString i}o];"
    ) rtaFreqs
  );
  rtaGraph = "asplit=32[main]${rtaTaps};[main]aformat=channel_layouts=stereo[mainout];${rtaBranches}[mainout]${rtaOuts}amerge=inputs=32,astats=metadata=1:reset=1:measure_perchannel=Peak_level+RMS_level:measure_overall=none,pan=stereo|c0=c0|c1=c1";
  # @meter label is load-bearing: without it mpv exposes no af-metadata/* for
  # astats, and the Live UI would have no real level meter/RTA.
  eqAf = "@meter:lavfi=[${
    lib.concatStringsSep "," (
      (lib.optional eqState.hpf.enabled "highpass=f=${toString eqState.hpf.freq}")
      ++ (map (
        band: "equalizer=f=${toString band.freq}:t=q:w=${toString band.q}:g=${toString band.gain}"
      ) eqState.bands)
      ++ [ rtaGraph ]
    )
  }]";
  eqDefaultsArg = builtins.toJSON eqState;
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
          # Gentle correction for a stereo pair of Polk T15 bookshelf speakers
          # (the eqState defaults above): lift the bass shelf (they roll off
          # around 60 Hz), tame boxy lower mids, add a little presence; the
          # HF shelf starts flat. Applied identically to both channels via
          # the ALSA/Behringer output.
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
