{
  pkgs,
  clipboard,
  windows,
}:
let
  inherit (pkgs) lib;
in
pkgs.writeShellApplication {
  name = "aqua-control";
  runtimeInputs = [ pkgs.coreutils ];
  text = ''
    : "''${AQUA_CONFIG_DIR:?Not running inside an Aqua session}"
    launcher() { ${lib.getExe pkgs.fuzzel} --config "$AQUA_CONFIG_DIR/fuzzel.ini" "$@"; }
    lock() { ${pkgs.systemd}/bin/systemctl --user start aqua-lock.service; }
    focus_existing() {
      local status=0
      ${lib.getExe windows} focus-app "$@" || status=$?
      case "$status" in
        0) exit 0 ;;
        5) return 0 ;; # No matching window: launch a new app below.
        *) exit "$status" ;;
      esac
    }
    case "''${1:-}" in
      launcher) launcher ;;
      terminal) shift; exec ${lib.getExe pkgs.alacritty} --config-file "$AQUA_CONFIG_DIR/alacritty.toml" "$@" ;;
      terminal-focus)
        focus_existing Alacritty org.alacritty.Alacritty
        exec "$0" terminal ;;
      files)
        focus_existing thunar org.xfce.Thunar
        exec ${lib.getExe pkgs.thunar} ;;
      browser)
        focus_existing firefox firefox-esr org.mozilla.firefox
        if command -v firefox >/dev/null 2>&1; then exec firefox; fi
        exec ${pkgs.gtk3}/bin/gtk-launch firefox.desktop ;;
      notifications) exec ${pkgs.swaynotificationcenter}/bin/swaync-client -t -sw ;;
      dock-focus|next-app|previous-app|close-window|minimize-window|toggle-fullscreen|close-app|hide-app|hide-others|overview)
        exec ${lib.getExe windows} "$1" ;;
      clipboard)
        choice=$(${lib.getExe clipboard} list | launcher --dmenu --prompt 'Clipboard › ') || exit 0
        [ -n "$choice" ] || exit 0
        printf '%s\n' "$choice" | ${lib.getExe clipboard} decode | ${pkgs.wl-clipboard}/bin/wl-copy
        ;;
      screenshot)
        geometry=""
        if [ "''${2:-area}" = area ]; then
          geometry=$(${lib.getExe pkgs.slurp}) || exit 0
          [ -n "$geometry" ] || exit 0
        fi
        if [ "''${3:-file}" = clipboard ]; then
          file=$(mktemp "''${XDG_RUNTIME_DIR:?}/aqua-shot-XXXXXX.png")
          trap 'rm -f "$file"' EXIT
        else
          directory="$(${pkgs.xdg-user-dirs}/bin/xdg-user-dir PICTURES)/Screenshots"
          mkdir -p "$directory"
          file=$(mktemp "$directory/Aqua-$(date +%F-%H%M%S)-XXXXXX.png")
        fi
        if [ -n "$geometry" ]; then
          ${lib.getExe pkgs.grim} -g "$geometry" "$file"
        else
          ${lib.getExe pkgs.grim} "$file"
        fi
        if [ "''${3:-file}" = clipboard ]; then
          ${pkgs.wl-clipboard}/bin/wl-copy --type image/png < "$file"
        else
          ${pkgs.libnotify}/bin/notify-send --app-name Aqua --icon camera-photo 'Screenshot saved' "$file"
        fi
        ;;
      lock) lock ;;
      audio) exec ${lib.getExe pkgs.pwvucontrol} ;;
      display-power) exec ${lib.getExe pkgs.wlopm} --toggle '*' ;;
      volume)
        case "''${2:-}" in
          up) ${pkgs.wireplumber}/bin/wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 10%+ ;;
          down) ${pkgs.wireplumber}/bin/wpctl set-volume @DEFAULT_AUDIO_SINK@ 10%- ;;
          mute) ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
          mic) ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle ;;
          *) exit 2 ;;
        esac ;;
      brightness)
        case "''${2:-}" in
          up) exec ${lib.getExe pkgs.brightnessctl} --class=backlight set +10% ;;
          down) exec ${lib.getExe pkgs.brightnessctl} --class=backlight set 10%- ;;
          *) exit 2 ;;
        esac ;;
      media) exec ${lib.getExe pkgs.playerctl} "''${2:?Missing player action}" ;;
      app-menu)
        choice=$(printf '%s\n' 'Hide app' 'Hide other apps' 'Close app windows' | launcher --dmenu --prompt 'Application › ') || exit 0
        case "$choice" in
          'Hide app') exec ${lib.getExe windows} hide-app ;;
          'Hide other apps') exec ${lib.getExe windows} hide-others ;;
          'Close app windows') exec ${lib.getExe windows} close-app ;;
        esac ;;
      system-menu)
        choice=$(printf '%s\n' 'About Aqua' 'System Settings' 'Lock Screen' 'Sleep / Log out / Power' | launcher --dmenu --prompt 'Aqua › ') || exit 0
        case "$choice" in
          'About Aqua') exec ${pkgs.libnotify}/bin/notify-send --app-name Aqua 'Aqua' 'macOS-inspired labwc desktop · not macOS' ;;
          'System Settings') exec "$0" settings ;;
          'Lock Screen') lock ;;
          'Sleep / Log out / Power') exec "$0" session-menu ;;
        esac ;;
      settings)
        choice=$(printf '%s\n' 'Audio' 'Network' 'Bluetooth' 'Displays' | launcher --dmenu --prompt 'Aqua › ') || exit 0
        case "$choice" in
          Audio) exec ${lib.getExe pkgs.pwvucontrol} ;;
          Network) exec ${pkgs.networkmanagerapplet}/bin/nm-connection-editor ;;
          Bluetooth) exec ${lib.getExe pkgs.blueman} ;;
          Displays) exec ${lib.getExe pkgs.wdisplays} ;;
        esac ;;
      session-menu)
        choice=$(printf '%s\n' 'Lock' 'Suspend' 'Log out' 'Restart' 'Power off' | launcher --dmenu --prompt 'Session › ') || exit 0
        case "$choice" in
          Lock) lock ;;
          Suspend) lock; ${pkgs.systemd}/bin/systemctl suspend ;;
          'Log out') exec ${lib.getExe pkgs.labwc} --exit ;;
          Restart) ${pkgs.systemd}/bin/systemctl reboot ;;
          'Power off') ${pkgs.systemd}/bin/systemctl poweroff ;;
        esac ;;
      *) echo 'Use aqua-control inside Aqua: launcher, terminal, terminal-focus, files, browser, dock-focus, settings, system-menu, app-menu, next-app, previous-app, overview, close-window, minimize-window, toggle-fullscreen, close-app, hide-app, hide-others, lock, audio, display-power, session-menu, notifications, clipboard, screenshot, volume, brightness, media' >&2; exit 2 ;;
    esac
  '';
}
