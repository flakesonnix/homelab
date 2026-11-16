{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.aqua;
  service = {
    wantedBy = [ "aqua-session.target" ];
    requisite = [ "aqua-session.target" ];
    partOf = [ "aqua-session.target" ];
    after = [ "aqua-session.target" ];
    unitConfig.ConditionEnvironment = [
      "XDG_CURRENT_DESKTOP=aqua"
      "WAYLAND_DISPLAY"
    ];
    serviceConfig.Restart = "on-failure";
    environment = {
      # A rebuild can replace service executables while the login wrapper's
      # imported environment still names an older package (without dock.json).
      AQUA_CONFIG_DIR = "${cfg.desktopPackage}/share/aqua";
      FONTCONFIG_FILE = "${cfg.desktopPackage}/share/aqua/fonts.conf";
    };
  };
  run =
    name: command:
    service
    // {
      description = "Aqua ${name}";
      serviceConfig = service.serviceConfig // {
        ExecStart = pkgs.writeShellScript "aqua-${name}" ''
          set -eu
          . ${cfg.desktopPackage}/share/aqua/session-path.sh
          ${command}
        '';
      };
    };
in
{
  config = lib.mkIf cfg.enable {
    systemd.user.targets.aqua-session = {
      description = "Aqua graphical session";
      bindsTo = [ "graphical-session.target" ];
      wants = [ "graphical-session-pre.target" ];
      after = [ "graphical-session-pre.target" ];
    };
    systemd.user.services = {
      aqua-windows =
        let
          unit = run "windows" "exec ${lib.getExe cfg.desktopPackage.windows} daemon";
        in
        unit
        // {
          serviceConfig = unit.serviceConfig // {
            Type = "notify";
            RestartSec = 2;
            RuntimeDirectory = "aqua-windows";
            RuntimeDirectoryMode = "0700";
          };
        };
      aqua-bar =
        (run "topbar" ''exec ${lib.getExe pkgs.waybar} --config "$AQUA_CONFIG_DIR/waybar.json" --style "$AQUA_CONFIG_DIR/waybar.css"'')
        // {
          after = service.after ++ [
            "aqua-notifications.service"
            "aqua-windows.service"
          ];
          wants = [
            "aqua-notifications.service"
            "aqua-windows.service"
          ];
        };
      aqua-dock =
        let
          unit = run "dock" "exec ${lib.getExe cfg.desktopPackage.dock}";
        in
        unit
        // {
          after = service.after ++ [ "aqua-windows.service" ];
          wants = [ "aqua-windows.service" ];
          serviceConfig = unit.serviceConfig // {
            Type = "notify";
            RestartSec = 2;
            RuntimeDirectory = "aqua-dock";
            RuntimeDirectoryMode = "0700";
          };
        };
      aqua-background = run "background" ''exec ${lib.getExe pkgs.swaybg} --mode fill --image "$AQUA_CONFIG_DIR/wallpaper.svg"'';
      aqua-polkit = run "polkit" "exec ${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
      aqua-notifications =
        let
          unit = run "notifications" ''exec ${pkgs.swaynotificationcenter}/bin/swaync --config "$AQUA_CONFIG_DIR/notifications.json" --style "$AQUA_CONFIG_DIR/notifications.css"'';
        in
        unit
        // {
          serviceConfig = unit.serviceConfig // {
            Type = "dbus";
            # The control API is registered after the notification API. Wait
            # for it before Waybar starts its swaync-client subscription.
            BusName = "org.erikreider.swaync.cc";
          };
        };
      aqua-clipboard =
        let
          unit = run "clipboard" ''
            exec ${pkgs.wl-clipboard}/bin/wl-paste --watch ${lib.getExe cfg.desktopPackage.clipboard} store
          '';
        in
        unit
        // {
          serviceConfig = unit.serviceConfig // {
            RuntimeDirectory = "aqua";
            RuntimeDirectoryMode = "0700";
          };
        };
      aqua-idle = run "idle" ''exec ${lib.getExe pkgs.swayidle} -w -C "$AQUA_CONFIG_DIR/idle.conf"'';
      aqua-lock = (run "lock" "true") // {
        wantedBy = [ ];
        serviceConfig = {
          Type = "notify";
          NotifyAccess = "all";
          ExecStart = pkgs.writeShellScript "aqua-lock" ''
            . ${cfg.desktopPackage}/share/aqua/session-path.sh
            # Foreground, single-instance locker. READY follows the compositor's
            # lock acknowledgement; before-sleep must wait for that, not a fork.
            exec ${lib.getExe pkgs.swaylock} --config "$AQUA_CONFIG_DIR/swaylock.conf" --ready-fd 3 \
              3> >(IFS= read -r && ${config.systemd.package}/bin/systemd-notify --ready)
          '';
        };
      };
    }
    // lib.optionalAttrs config.networking.networkmanager.enable {
      aqua-network = run "network" "exec ${lib.getExe pkgs.networkmanagerapplet} --indicator";
    };
  };
}
