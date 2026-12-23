{
  lib,
  toggles,
  ...
}:
# No packages: this file only ever set dconf.settings (plus dconf.enable,
# whose effect the homeEnv core covers by loading all `dconf` attrs).
lib.optionalAttrs (toggles.gnomeShell.enable or false) {
  packages = [ ];
  files = { };
  sessionVariables = { };
  systemdUserServices = { };
  dconf = {
    "org/gnome/shell" = {
      disable-user-extensions = false;
      enabled-extensions = [
        "dash-to-dock@micxgx.gmail.com"
        "appindicatorsupport@rgcjonas.gmail.com"
        "caffeine@patapon.info"
        "user-theme@gnome-shell-extensions.gcampax.github.com"
        "vicinae@dagimg-dot"
      ];
    };

    # Ubuntu-ähnliches Dock unten, weicht Fenstern bei Überlappung.
    "org/gnome/shell/extensions/dash-to-dock" = {
      dock-position = "BOTTOM";
      extend-height = true;
      dash-max-icon-size = 48;
      autohide = false;
      intellihide = true;
      show-trash = false;
    };
  };
}
