pkgs:
let
  inherit (pkgs) lib;
  inherit (lib) mkOption types;
in
{
  mkMediaPopup = pkgs.writeShellApplication {
    name = "waybar-media-popup";
    runtimeInputs = with pkgs; [
      playerctl
      curl
      libnotify
      coreutils
      gnused
    ];
    text = ''
      title=$(playerctl metadata title 2>/dev/null)
      artist=$(playerctl metadata artist 2>/dev/null)
      album=$(playerctl metadata album 2>/dev/null)
      art_url=$(playerctl metadata mpris:artUrl 2>/dev/null)

      [ -z "$title" ] && exit 0

      body=""
      [ -n "$artist" ] && body="$artist"
      [ -n "$album" ] && body="$body\n$album"

      art_file=""
      if [ -n "$art_url" ]; then
        case "$art_url" in
          file://*)
            # file:// paths may be percent-encoded (spaces as %20).
            art_file=$(printf '%s' "''${art_url#file://}" | sed 's/%20/ /g')
            ;;
          http*)
            art_file=$(mktemp /tmp/waybar-media-art.XXXXXX.jpg)
            curl --max-time 10 --proto '=http,https' -sf "$art_url" -o "$art_file" 2>/dev/null \
              || art_file=""
            ;;
        esac
      fi

      icon_args=()
      [ -n "$art_file" ] && [ -f "$art_file" ] && icon_args=(-i "$art_file")

      notify-send "''${icon_args[@]}" \
        -t 4000 \
        -h string:x-canonical-private-synchronous:media-popup \
        "$title" "$(printf '%b' "$body")"
    '';
  };

  mkPlayerPicker = pkgs.writeShellApplication {
    name = "waybar-player-picker";
    runtimeInputs = with pkgs; [
      playerctl
      fuzzel
    ];
    text = ''
      players=$(playerctl -l 2>/dev/null)
      count=$(printf '%s' "$players" | grep -c . || true)
      count=''${count:-0}

      if [ "$count" -le 1 ]; then
        playerctl next
      else
        selected=$(printf '%s\n' "$players" | fuzzel --dmenu --prompt "Player: " --width 30)
        [ -n "$selected" ] && playerctl -p "$selected" play-pause
      fi
    '';
  };

  mkNotifCounter =
    spec:
    let
      inherit (import ./types.nix { inherit lib; }) checked;
      s = checked (types.submodule {
        options.icons = mkOption {
          type = types.submodule {
            options = {
              active = mkOption {
                type = types.nonEmptyStr;
                default = "󱅫";
              };
              inactive = mkOption {
                type = types.nonEmptyStr;
                default = "󰂚";
              };
            };
          };
          default = { };
        };
      }) spec;
    in
    pkgs.writeShellApplication {
      name = "waybar-notifications";
      runtimeInputs = with pkgs; [
        mako
        jq
      ];
      text = ''
        if ! output=$(makoctl list 2>/dev/null); then
          printf '{"text":"${s.icons.inactive}","class":"inactive","tooltip":"No notifications"}\n'
          exit 0
        fi
        count=$(printf '%s' "$output" | jq -r '[.data[].notifications | length] | add // 0' 2>/dev/null || echo 0)
        count=''${count:-0}
        if [ "$count" -gt 0 ]; then
          printf '{"text":"${s.icons.active} %s","class":"active","tooltip":"%s notifications"}\n' "$count" "$count"
        else
          printf '{"text":"${s.icons.inactive}","class":"inactive","tooltip":"No notifications"}\n'
        fi
      '';
    };
}
