{
  pkgs,
  settings ? { },
}:
let
  inherit (pkgs) lib;
  cfg =
    (lib.evalModules {
      modules = [
        (import ./settings.nix { inherit lib; })
        { config = settings; }
      ];
    }).config;
  fonts = [
    pkgs.inter
    pkgs.iosevka
    pkgs.nerd-fonts.symbols-only
    pkgs.noto-fonts-color-emoji
  ];
  fontconfig = pkgs.runCommand "aqua-fonts.conf" { } ''
    # A stale cache for a mutable Nix profile can point at removed font files.
    # Keep Aqua's cache separate, without deleting the user's other caches.
    substitute ${
      pkgs.makeFontsConf {
        fontDirectories = fonts;
        impureFontDirectories = [ ];
      }
    } "$out" --replace-fail \
      '<cachedir prefix="xdg">fontconfig</cachedir>' \
      '<cachedir prefix="xdg">aqua/fontconfig</cachedir>'
  '';
  iconIndex = pkgs.writeText "aqua-icons-index.theme" ''
    [Icon Theme]
    Name=Aqua
    Comment=WhiteSur with complete standard icon fallbacks
    Inherits=WhiteSur-dark,Adwaita,hicolor
    Directories=16x16/apps

    [16x16/apps]
    Size=16
    Type=Fixed
    Context=Applications
  '';
  clipboard = pkgs.writeShellScriptBin "aqua-cliphist" ''
    set -eu
    # Keep history separate from other desktops, including user cliphist config.
    unset CLIPHIST_DB_PATH CLIPHIST_CONFIG_PATH
    exec ${lib.getExe pkgs.cliphist} --db-path "''${XDG_RUNTIME_DIR:?}/aqua/clipboard.db" --config-path /dev/null "$@"
  '';
  windows = import ./windows.nix { inherit pkgs; };
  # Local build only: unrelated desktops keep the unmodified SFWBar package.
  dock = pkgs.sfwbar.overrideAttrs (old: {
    pname = "aqua-sfwbar";
    patches = (old.patches or [ ]) ++ [ ./sfwbar-fallback-icon.patch ];
  });
  theme = import ./theme.nix { inherit pkgs; };
  controls = import ./commands.nix { inherit pkgs clipboard windows; };
  command = "${lib.getExe controls}";
  json = pkgs.formats.json { };
  ini = pkgs.formats.ini { };
  css =
    file:
    lib.replaceStrings [ "@font@" "@iconSize@" ] [ cfg.font (toString cfg.dock.iconSize) ] (
      builtins.readFile file
    );
  # The database precedes the existing user DB only for Aqua's interface keys.
  # Other application settings still fall through to the existing user profile.
  dconfSource = pkgs.writeTextDir "aqua" ''
    [org/gnome/desktop/interface]
    color-scheme='prefer-dark'
    gtk-theme='WhiteSur-Dark'
    icon-theme='Aqua'
    font-name='${cfg.font} 11'
    accent-color='blue'

    [org/gnome/desktop/wm/preferences]
    button-layout='close,minimize,maximize:'
  '';
  dconfDatabase = pkgs.runCommand "aqua-dconf" { nativeBuildInputs = [ pkgs.dconf ]; } ''
    dconf compile "$out" ${dconfSource}
  '';
  files = {
    "fonts.conf" = fontconfig;
    "session-path.sh" = ./session-path.sh;
    "labwc/rc.xml" = pkgs.writeText "aqua-rc.xml" (
      import ./rc.nix {
        inherit lib;
        settings = cfg;
        commands = command;
      }
    );
    "labwc/menu.xml" = pkgs.writeText "aqua-menu.xml" ''
      <?xml version="1.0"?>
      <openbox_menu><menu id="root-menu" label="Aqua">
        <separator label="Aqua" />
        <item label="Applications"><action name="Execute" command="${command} launcher" /></item>
        <item label="Files"><action name="Execute" command="${command} files" /></item>
        <item label="Terminal"><action name="Execute" command="${command} terminal" /></item>
        <separator />
        <menu id="client-list-combined-menu" />
        <item label="Settings"><action name="Execute" command="${command} settings" /></item>
        <item label="Lock"><action name="Execute" command="${command} lock" /></item>
        <item label="Session"><action name="Execute" command="${command} session-menu" /></item>
      </menu></openbox_menu>
    '';
    "waybar.json" = json.generate "aqua-waybar.json" {
      name = "aqua";
      layer = "top";
      position = "top";
      height = 28;
      spacing = 2;
      "modules-left" = [
        "custom/aqua"
        "custom/active-app"
        "custom/app-menu"
      ];
      "modules-center" = [ ];
      "modules-right" = [
        "idle_inhibitor"
        "network"
        "pulseaudio"
        "bluetooth"
        "battery"
        "tray"
        "custom/spotlight"
        "custom/notifications"
        "clock"
      ];
      "custom/aqua" = {
        format = "◈";
        tooltip-format = "Aqua system menu";
        on-click = "${command} system-menu";
      };
      "custom/active-app" = {
        exec = "${lib.getExe windows} watch-active-app";
        return-type = "json";
        restart-interval = 1;
        max-length = 32;
        escape = true;
        on-click = "${command} app-menu";
      };
      "custom/app-menu" = {
        format = "▾";
        tooltip-format = "Application actions · Hide / Close";
        on-click = "${command} app-menu";
      };
      clock = {
        format = "{:%a  %d %b   %H:%M}";
        tooltip-format = "<big>{:%B %Y}</big>\n<tt><small>{calendar}</small></tt>";
        on-click = "${command} notifications";
        calendar = {
          mode = "month";
          mode-mon-col = 3;
          weeks-pos = "left";
        };
      };
      idle_inhibitor = {
        format = "{icon}";
        format-icons = {
          activated = "󰅶";
          deactivated = "󰾪";
        };
      };
      network = {
        format-wifi = "󰤨";
        format-ethernet = "󰈀";
        format-disconnected = "󰤭";
        tooltip-format = "{ifname}: {ipaddr}\n{essid} ({signalStrength}%)";
        on-click = "${pkgs.networkmanagerapplet}/bin/nm-connection-editor";
      };
      pulseaudio = {
        format = "{icon} {volume}%";
        format-muted = "󰝟";
        format-icons.default = [
          "󰕿"
          "󰖀"
          "󰕾"
        ];
        on-click = lib.getExe pkgs.pwvucontrol;
        on-click-right = "${command} volume mute";
        scroll-step = 5;
      };
      bluetooth = {
        format = "󰂯";
        format-disabled = "󰂲";
        format-connected = "󰂱 {num_connections}";
        tooltip-format = "{status}";
        on-click = lib.getExe pkgs.blueman;
      };
      battery = {
        format = "{icon} {capacity}%";
        format-charging = "󰂄 {capacity}%";
        format-icons = [
          "󰂎"
          "󰁺"
          "󰁼"
          "󰁿"
          "󰂁"
          "󰁹"
        ];
        states = {
          warning = 20;
          critical = 10;
        };
        tooltip-format = "{timeTo} · {power} W";
      };
      "custom/notifications" = {
        exec = "${pkgs.swaynotificationcenter}/bin/swaync-client -swb";
        return-type = "json";
        format = "{icon}";
        format-icons = {
          notification = "󱅫";
          none = "󰂚";
          dnd-notification = "󰂛";
          dnd-none = "󰂛";
          inhibited-notification = "󰂛";
          inhibited-none = "󰂛";
          dnd-inhibited-notification = "󰂛";
          dnd-inhibited-none = "󰂛";
        };
        on-click = "${command} notifications";
        on-click-right = "${pkgs.swaynotificationcenter}/bin/swaync-client -d -sw";
        escape = true;
      };
      tray = {
        icon-size = 16;
        spacing = 8;
      };
      "custom/spotlight" = {
        format = "⌕";
        tooltip-format = "Spotlight-style search · Super+Space";
        on-click = "${command} launcher";
      };
    };
    "waybar.css" = pkgs.writeText "aqua-waybar.css" (css ./shell.css);
    "switcher.css" = pkgs.writeText "aqua-switcher.css" (css ./switcher.css);
    "dock.config" = pkgs.writeText "aqua-dock.config" ''
      #Api2
      IconTheme = "Aqua"
      menu "aqua-window" {
        item { value = "Show window"; icon = "view-restore-symbolic"; action = Focus(); }
        item { value = "Minimize"; icon = "window-minimize-symbolic"; action = Minimize(); }
        item { value = "Toggle maximize"; icon = "window-maximize-symbolic"; action = ToggleMaximize(); }
        separator;
        item { value = "Close window"; icon = "window-close-symbolic"; action = Close(); }
      }
      function ToggleMaximize() {
        If !WindowInfo("maximized")
          Maximize();
        Else
          UnMaximize();
      }
      bar "aqua" {
        edge = "bottom"
        layer = "top"
        # Request a small minimum; GTK expands to fit the launchers and tasks.
        size = "${toString (cfg.dock.iconSize + 20)}"
        margin = 10
        halign = "center"
        mirror = "*"
        exclusive_zone = "${if cfg.dock.hideDelay == 0 then "auto" else "0"}"
        sensor = ${toString cfg.dock.hideDelay}
        sensor_delay = 150
        transition = 120
        button { value = "system-file-manager"; tooltip = "Files"; action[LeftClick] = Exec("${command} files"); }
        button { value = "view-app-grid-symbolic"; tooltip = "Applications"; action[LeftClick] = Exec("${command} launcher"); }
        button { value = "firefox"; tooltip = "Browser"; action[LeftClick] = Exec("${command} browser"); }
        button { value = "Alacritty"; tooltip = "Terminal"; action[LeftClick] = Exec("${command} terminal-focus"); }
        ${lib.concatMapStringsSep "\n" (pin: ''
          button {
            value = ${builtins.toJSON pin.icon};
            tooltip = ${builtins.toJSON pin.name};
            action[LeftClick] = Exec(${builtins.toJSON (lib.escapeShellArgs pin.command)});
          }
        '') cfg.dock.extraPins}
        label { style = "separator"; value = "│"; }
        taskbar {
          group = "popup"
          icons = true
          labels = false
          tooltips = true
          sort = false
          group_icons = true
          group_labels = true
          group_cols = 1
          title_width = 28
          action[LeftClick] = Focus();
          action[MiddleClick] = Minimize();
          action[RightClick] = Menu("aqua-window");
        }
      }
    '';
    "dock.css" = pkgs.writeText "aqua-dock.css" (css ./dock.css);
    "notifications.json" = json.generate "aqua-notifications.json" {
      positionX = "right";
      positionY = "top";
      layer = "overlay";
      control-center-layer = "overlay";
      control-center-margin-top = 40;
      control-center-margin-right = 10;
      control-center-width = 380;
      notification-window-width = 380;
      timeout = 6;
      timeout-low = 4;
      timeout-critical = 0;
      hide-on-action = true;
      fit-to-screen = true;
      widgets = [
        "title"
        "dnd"
        "notifications"
        "mpris"
      ];
      widget-config = {
        title = {
          text = "Aqua · Notifications";
          clear-all-button = true;
          button-text = "Clear";
        };
        dnd.text = "Do not disturb";
        mpris = {
          autohide = true;
          show-album-art = "when-available";
        };
      };
    };
    "notifications.css" = pkgs.writeText "aqua-notifications.css" (css ./notifications.css);
    "fuzzel.ini" = ini.generate "aqua-fuzzel.ini" {
      main = {
        font = "${cfg.font}:size=12";
        prompt = ''"Search › "'';
        width = 42;
        lines = 9;
        icons-enabled = "yes";
        icon-theme = "Aqua";
        terminal = "${command} terminal";
      };
      colors = {
        background = "202733f5";
        text = "edf1faff";
        match = "b9c5f5ff";
        selection = "354c70ff";
        selection-text = "f2f6ffff";
        selection-match = "b9c5f5ff";
        border = "7eaeedcc";
      };
      border = {
        width = 1;
        radius = 14;
      };
    };
    "swaylock.conf" = pkgs.writeText "aqua-swaylock.conf" ''
      color=182131
      font=${cfg.font}
      indicator-radius=72
      indicator-thickness=5
      inside-color=202733ee
      ring-color=7eaeed
      key-hl-color=b9b3ef
      text-color=edf1fa
      show-failed-attempts
      ignore-empty-password
    '';
    "idle.conf" = pkgs.writeText "aqua-idle.conf" ''
      timeout ${toString cfg.idle.lockAfter} '${command} lock'
      timeout ${toString cfg.idle.powerOffAfter} '${lib.getExe pkgs.wlopm} --off "*"' resume '${lib.getExe pkgs.wlopm} --on "*"'
      before-sleep '${command} lock'
      after-resume '${lib.getExe pkgs.wlopm} --on "*"'
      lock '${command} lock'
    '';
    "alacritty.toml" = (pkgs.formats.toml { }).generate "aqua-alacritty.toml" {
      window = {
        padding = {
          x = 14;
          y = 12;
        };
        dynamic_padding = true;
      };
      font = {
        size = 11;
        normal.family = "Iosevka";
      };
      keyboard.bindings = [
        {
          key = "C";
          mods = "Super";
          action = "Copy";
        }
        {
          key = "V";
          mods = "Super";
          action = "Paste";
        }
      ];
      colors = {
        primary = {
          background = "#202733";
          foreground = "#edf1fa";
        };
        normal = {
          black = "#202733";
          red = "#e7a5b3";
          green = "#a6cfbc";
          yellow = "#e5c99f";
          blue = "#7eaeed";
          magenta = "#b9b3ef";
          cyan = "#9ccedb";
          white = "#d7dfef";
        };
      };
    };
    "dconf-profile" = pkgs.writeText "aqua-dconf-profile" ''
      user-db:aqua
      file-db:${dconfDatabase}
      user-db:user
    '';
    "wallpaper.svg" = ./wallpaper.svg;
  };
in
assert lib.assertMsg (
  cfg.idle.powerOffAfter > cfg.idle.lockAfter
) "Aqua: idle.powerOffAfter must exceed idle.lockAfter";
pkgs.runCommand "aqua-desktop"
  {
    passthru = {
      inherit
        files
        controls
        clipboard
        windows
        dock
        fonts
        ;
      settings = cfg;
    };
  }
  ''
    mkdir -p "$out/share/aqua" "$out/bin"
    mkdir -p "$out/share/icons/Aqua/16x16/apps"
    ln -s ${iconIndex} "$out/share/icons/Aqua/index.theme"
    ln -s ${theme}/share/themes "$out/share/themes"
    ln -s ${lib.getExe controls} "$out/bin/aqua-control"
    ln -s ${lib.getExe windows} "$out/bin/aqua-windows"
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: source: ''
        mkdir -p "$out/share/aqua/$(dirname ${lib.escapeShellArg name})"
        ln -s ${source} "$out/share/aqua/"${lib.escapeShellArg name}
      '') files
    )}
  ''
