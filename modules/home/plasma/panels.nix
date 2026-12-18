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
        height = 30;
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
                # macOS clock: "Mon 12 Jan  14:30" (Qt format tokens).
                format = {
                  custom = "ddd d MMM";
                };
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
      # PM has no iconSize option; panel height alone drives the icon
      # size (64px panel -> ~48px icons). Plasma panels have no dock
      # magnification — the separator + trash below are spacing
      # widgets (raw plugin-name strings are PM-valid widget entries).
      {
        location = "bottom";
        height = 64;
        floating = true;
        alignment = "center";
        lengthMode = "fit";
        opacity = "translucent";
        hiding = "none";
        screen = "all";
        widgets = [
          {
            iconTasks = {
              launchers = [
                "preferred://browser"
                "applications:org.kde.dolphin.desktop"
                "applications:org.kde.konsole.desktop"
                "applications:org.kde.kate.desktop"
                "applications:systemsettings.desktop"
              ];
              iconsOnly = true;
              appearance = {
                showTooltips = true;
                iconSpacing = "medium";
                rows.maximum = 1; # single-row dock
              };
            };
          }
          "org.kde.plasma.marginsseparator"
          "org.kde.plasma.trash"
        ];
      }
    ];
  };
}
