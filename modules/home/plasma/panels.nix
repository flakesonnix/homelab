{
  lib,
  osConfig,
  ...
}:
let
  # Declared by modules/nixos/plasma.nix; absent on hosts without the profile.
  mac =
    osConfig.lucy.plasma.macos or {
      enable = false;
      theme = "dark";
      accent = "#0a84ff";
    };
in
{
  config = lib.mkIf mac.enable {
    programs.plasma.panels = [
      # Menu bar: launcher, global menu, flexible gap, tray, clock.
      {
        location = "top";
        height = 32;
        floating = true;
        lengthMode = "fill";
        opacity = "translucent";
        hiding = "none";
        screen = "all";
        widgets = [
          # Icon-only; kickoff shows no label unless menuLabel is set.
          { kickoff.icon = "start-here"; }
          { appMenu = { }; }
          { panelSpacer.expanding = true; }
          {
            systemTray = {
              items.shown = [
                "org.kde.plasma.networkmanagement"
                "org.kde.plasma.volume"
                "org.kde.plasma.battery"
                "org.kde.plasma.bluetooth"
                "org.kde.plasma.notifications"
              ];
            };
          }
          {
            digitalClock = {
              date = {
                enable = true;
                format = "shortDate";
                position = "besideTime";
              };
              time = {
                showSeconds = "never";
                format = "24h";
              };
            };
          }
        ];
      }
      # Dock: icons-only task manager hugging its launchers.
      {
        location = "bottom";
        height = 72;
        floating = true;
        alignment = "center";
        lengthMode = "fit";
        opacity = "translucent";
        hiding = "none";
        screen = "all";
        widgets = [
          {
            iconTasks.launchers = [
              "preferred://browser"
              "applications:org.kde.dolphin.desktop"
              "applications:org.kde.konsole.desktop"
              "applications:org.kde.kate.desktop"
              "applications:systemsettings.desktop"
            ];
          }
        ];
      }
    ];
  };
}
