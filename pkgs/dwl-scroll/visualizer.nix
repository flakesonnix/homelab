# Transparent spectrum above swaybg (background), but below normal windows.
{
  pkgs,
  settings,
}:
let
  inherit (pkgs) lib;
  # Fail on dead capture workers so the session service can restart them.
  # Keep this patch local to the wallpaper visualizer.
  kwybars = pkgs.kwybars.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./patches/kwybars-audio-recovery.patch ];
  });
  rgba =
    color:
    "rgba(${
      lib.concatMapStringsSep ", "
        (offset: toString (lib.fromHexString (builtins.substring offset 2 color)))
        [
          0
          2
          4
        ]
    }, 0.65)";
  configFile = (pkgs.formats.toml { }).generate "dwl-scroll-visualizer.toml" {
    overlay = {
      monitor_mode = "all";
      layer = "bottom";
      position = "bottom";
      full_length = true;
      height = 240;
      anchor_margin = 24;
      margin_left = 24;
      margin_right = 24;
      fade_in_ms = 180;
      fade_out_ms = 350;
    };
    visualizer = {
      backend = "cava";
      layout = "line";
      bars = 64;
      bar_width = 10;
      gap = 6;
      bar_corner_radius = 4;
      framerate = 30;
      color_mode = "gradient";
      gradient_direction = "vertical";
      color_rgba = rgba settings.colors.focus;
      color2_rgba = rgba settings.colors.urgent;
    };
    daemon = {
      enabled = true;
      stop_on_silence = true;
      activity_threshold = 0.035;
      activate_delay_ms = 180;
      deactivate_delay_ms = 2200;
      overlay_command = lib.getExe' kwybars "kwybars-overlay";
    };
  };
in
(pkgs.writeShellScriptBin "dwl-scroll-visualizer" ''
  # The cava backend spawns `cava` from PATH.
  export PATH=${lib.makeBinPath [ pkgs.cava ]}:$PATH
  export GDK_BACKEND=wayland
  exec ${lib.getExe' kwybars "kwybars-daemon"} --config ${configFile}
'').overrideAttrs
  (_: {
    passthru = { inherit configFile kwybars; };
  })
