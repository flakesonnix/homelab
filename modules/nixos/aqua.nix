{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.aqua;
  desktop = import ../../pkgs/aqua {
    inherit pkgs;
    inherit (cfg) settings;
  };
  # Only these variables cross into D-Bus/systemd. Never import the entire shell
  # environment (which may contain tokens).
  variables = [
    "WAYLAND_DISPLAY"
    "DISPLAY"
    "XDG_CURRENT_DESKTOP"
    "XDG_SESSION_DESKTOP"
    "XDG_SESSION_TYPE"
    "XDG_DATA_DIRS"
    "AQUA_CONFIG_DIR"
    "AQUA_SESSION_PATH"
    "DCONF_PROFILE"
    "FONTCONFIG_FILE"
    "GTK_THEME"
    "QT_QPA_PLATFORMTHEME"
    "QT_PLUGIN_PATH"
    "XCURSOR_THEME"
    "XCURSOR_SIZE"
    "XCURSOR_PATH"
    "XKB_DEFAULT_LAYOUT"
    "XKB_DEFAULT_VARIANT"
    "LABWC_PID"
    "_JAVA_AWT_WM_NONREPARENTING"
  ];
  systemctl = "${config.systemd.package}/bin/systemctl";
  startup = pkgs.writeShellScript "aqua-startup" ''
    set -eu
    ${systemctl} --user import-environment ${lib.concatStringsSep " " variables}
    ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd ${lib.concatStringsSep " " variables}
    # Restart portal frontends after the new environment is visible. Otherwise
    # a daemon from a previous desktop may keep that desktop's portal selection.
    ${systemctl} --user stop xdg-desktop-portal.service xdg-desktop-portal-gtk.service xdg-desktop-portal-wlr.service
    ${systemctl} --user start aqua-session.target
  '';
  session = pkgs.writeShellScriptBin "aqua-session" ''
    set -eu
    # A nested Aqua compositor would otherwise steal the real session's bus,
    # portals and services. Headless/nested validation runs labwc directly.
    if [ -n "''${WAYLAND_DISPLAY:-}" ] || [ -n "''${DISPLAY:-}" ]; then
      echo 'Start Aqua from the login manager or a fresh TTY, not inside another desktop.' >&2
      exit 1
    fi
    cleanup() {
      ${systemctl} --user stop aqua-session.target graphical-session.target || true
      ${systemctl} --user stop xdg-desktop-portal.service xdg-desktop-portal-gtk.service xdg-desktop-portal-wlr.service || true
      # systemd only; a fresh desktop re-imports its own D-Bus environment.
      ${systemctl} --user unset-environment ${lib.concatStringsSep " " variables} || true
    }
    trap cleanup EXIT
    export XDG_CURRENT_DESKTOP=aqua
    export XDG_SESSION_DESKTOP=aqua
    export XDG_SESSION_TYPE=wayland
    export AQUA_CONFIG_DIR=${desktop}/share/aqua
    export XDG_DATA_DIRS=${desktop}/share:${pkgs.whitesur-gtk-theme}/share:${pkgs.whitesur-icon-theme}/share:${pkgs.adwaita-icon-theme}/share:${pkgs.hicolor-icon-theme}/share:''${XDG_DATA_DIRS:-/run/current-system/sw/share}
    export DCONF_PROFILE="$AQUA_CONFIG_DIR/dconf-profile"
    export FONTCONFIG_FILE="$AQUA_CONFIG_DIR/fonts.conf"
    export GTK_THEME=WhiteSur-Dark
    # Qt 6 follows the same interface settings (dark, accent) that GTK reads from
    # dconf, without touching qt5ct/qt6ct/Kvantum configuration of other desktops.
    export QT_QPA_PLATFORMTHEME=qgnomeplatform
    export QT_PLUGIN_PATH=${pkgs.qgnomeplatform-qt6}/lib/qt-6/plugins''${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}
    export XKB_DEFAULT_LAYOUT=${lib.escapeShellArg config.services.xserver.xkb.layout}
    export XKB_DEFAULT_VARIANT=${lib.escapeShellArg config.services.xserver.xkb.variant}
    # Our wrapper owns activation environment cleanup, not labwc's generic
    # updater (which would clear it after cleanup).
    export LABWC_UPDATE_ACTIVATION_ENV=0
    ${cfg.extraSessionCommands}
    # Preserve the actual login/session search path for Aqua's systemd services.
    export AQUA_SESSION_PATH="$PATH"
    # Store defaults always apply; a personal ~/.config/aqua/labwc may override
    # the compositor configuration only.
    labwc_dir="$AQUA_CONFIG_DIR/labwc"
    personal="''${XDG_CONFIG_HOME:-$HOME/.config}/aqua/labwc"
    if [ -d "$personal" ]; then labwc_dir="$personal"; fi
    ${lib.getExe cfg.package} -C "$labwc_dir" -s ${startup} &
    compositor=$!
    trap 'kill -TERM "$compositor" 2>/dev/null || true; wait "$compositor" || true; exit 0' HUP INT TERM
    wait "$compositor"
  '';
  sessionPackage =
    pkgs.runCommand "aqua-session"
      {
        passthru.providedSessions = [ "aqua" ];
      }
      ''
        mkdir -p "$out/share/wayland-sessions" "$out/bin"
        ln -s ${lib.getExe session} "$out/bin/aqua-session"
        cat > "$out/share/wayland-sessions/aqua.desktop" <<EOF
        [Desktop Entry]
        Name=Aqua
        Comment=Aqua floating Wayland desktop
        Exec=${lib.getExe session}
        Type=Application
        DesktopNames=aqua
        EOF
      '';
in
{
  imports = [ ./aqua/services.nix ];
  options.lucy.aqua = {
    enable = lib.mkEnableOption "the independent Aqua floating desktop session";
    package = lib.mkPackageOption pkgs "labwc" { };
    settings = lib.mkOption {
      type = lib.types.submodule (import ../../pkgs/aqua/settings.nix { inherit lib; });
      default = { };
      description = "System defaults for Aqua sessions; users can override compositor config in ~/.config/aqua/labwc.";
    };
    desktopPackage = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = desktop;
      description = "Rendered, immutable Aqua assets and helpers.";
    };
    extraSessionCommands = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Session-local environment setup before labwc; never applied to dwl or other sessions.";
    };
  };
  config = lib.mkIf cfg.enable {
    # Intentionally not programs.labwc.enable: register only Aqua, not a second,
    # unconfigured stock labwc session. No greeter/default-session assignments.
    services.displayManager.sessionPackages = [ sessionPackage ];
    services.graphical-desktop.enable = true;
    hardware.graphics.enable = true;
    security.polkit.enable = true;
    security.pam.services.swaylock = { };
    programs.xwayland.enable = lib.mkDefault true;
    programs.dconf.enable = lib.mkDefault true;
    programs.thunar.enable = true;
    services.gvfs.enable = true;
    services.tumbler.enable = true;
    services.udisks2.enable = true;
    services.upower.enable = true;
    environment.systemPackages = [
      sessionPackage
      desktop
      cfg.package
      pkgs.alacritty
      pkgs.fuzzel
      desktop.dock
      pkgs.waybar
      pkgs.swaynotificationcenter
      pkgs.wdisplays
      pkgs.wl-clipboard
      pkgs.pwvucontrol
      pkgs.networkmanagerapplet
      pkgs.blueman
    ];
    fonts.packages = desktop.fonts;
    xdg.portal = {
      enable = true;
      wlr.enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      config.aqua = {
        default = [ "gtk" ];
        "org.freedesktop.impl.portal.ScreenCast" = [ "wlr" ];
        "org.freedesktop.impl.portal.Screenshot" = [ "wlr" ];
      };
    };
  };
}
