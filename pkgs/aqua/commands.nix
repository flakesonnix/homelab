{ pkgs, clipboard }:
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
    case "''${1:-}" in
      launcher) launcher ;;
      terminal) shift; exec ${lib.getExe pkgs.alacritty} --config-file "$AQUA_CONFIG_DIR/alacritty.toml" "$@" ;;
      files) exec ${lib.getExe pkgs.thunar} ;;
      browser)
        if command -v firefox >/dev/null 2>&1; then exec firefox; fi
        exec ${pkgs.gtk3}/bin/gtk-launch firefox.desktop ;;
      notifications) exec ${pkgs.swaynotificationcenter}/bin/swaync-client -t -sw ;;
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
        directory="$(${pkgs.xdg-user-dirs}/bin/xdg-user-dir PICTURES)/Screenshots"
        mkdir -p "$directory"
        file=$(mktemp "$directory/Aqua-$(date +%F-%H%M%S)-XXXXXX.png")
        if [ -n "$geometry" ]; then
          ${lib.getExe pkgs.grim} -g "$geometry" "$file"
        else
          ${lib.getExe pkgs.grim} "$file"
        fi
        ${pkgs.wl-clipboard}/bin/wl-copy --type image/png < "$file"
        ${pkgs.libnotify}/bin/notify-send --app-name Aqua --icon camera-photo 'Screenshot saved' "$file"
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
      *) echo 'Use aqua-control inside Aqua: launcher, terminal, files, browser, settings, lock, audio, display-power, session-menu, notifications, clipboard, screenshot, volume, brightness, media' >&2; exit 2 ;;
    esac
  '';
}
