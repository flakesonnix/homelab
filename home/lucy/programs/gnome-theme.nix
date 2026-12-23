{
  lib,
  pkgs,
  toggles,
  osConfig,
  stylixColors,
  ...
}:
let
  # HM `gtk` generation (modules/misc/gtk/{default,gtk3,gtk4,gtk2,lib}.nix),
  # replicated for the merged pre-conversion values:
  # - font/iconTheme/extraConfig: this file (mkForce Iosevka 11, Papirus-Dark)
  # - theme "adw-gtk3": stylix HM gtk target (polarity dark), not this file
  # - cursorTheme HelloKittyPeachMilkDonut/32: home.pointerCursor data
  #   (bundles/core.nix) via stylix target gtk.enable + pointerCursor.gtk
  # - colorScheme: null (no gtk-interface-color-scheme / prefer-dark bool;
  #   prefer-dark comes solely from extraConfig below)
  # theme/cursor packages themselves are installed by the stylix /
  # pointerCursor subsystems; HM's collectGtkPackages added font+icon
  # packages from gtk2/3/4, which are listed in `packages` below.
  font = {
    name = "Iosevka";
    size = 11;
    package = pkgs.iosevka;
  };
  iconTheme = {
    name = "Papirus-Dark";
    package = pkgs.papirus-icon-theme;
  };
  theme = {
    name = "adw-gtk3";
  };
  cursorTheme = {
    name = "HelloKittyPeachMilkDonut";
    size = 32;
  };
  colorScheme = null;

  # Mirrors gtkLib.mkGtkSettings from HM modules/misc/gtk/lib.nix.
  mkGtkSettings =
    gtkVersion:
    lib.optionalAttrs (font != null) {
      gtk-font-name = "${font.name} ${toString (if font.size != null then font.size else 11)}";
    }
    // lib.optionalAttrs (theme != null) { "gtk-theme-name" = theme.name; }
    // lib.optionalAttrs (iconTheme != null) { "gtk-icon-theme-name" = iconTheme.name; }
    // lib.optionalAttrs (cursorTheme != null) { "gtk-cursor-theme-name" = cursorTheme.name; }
    // lib.optionalAttrs (cursorTheme != null && cursorTheme.size != null) {
      "gtk-cursor-theme-size" = cursorTheme.size;
    }
    // lib.optionalAttrs (colorScheme == "dark") { "gtk-application-prefer-dark-theme" = true; }
    // lib.optionalAttrs (gtkVersion == 4 && colorScheme != null) {
      "gtk-interface-color-scheme" = colorScheme;
    };

  # Same toINI construction as HM gtk3.nix/gtk4.nix.
  toIni = lib.generators.toINI {
    mkKeyValue =
      key: value:
      let
        value' = if lib.isBool value then lib.boolToString value else toString value;
      in
      "${lib.escape [ "=" ] key}=${value'}";
  };

  gtk3Settings = mkGtkSettings 3 // {
    gtk-application-prefer-dark-theme = 1;
  };
  gtk4Settings = mkGtkSettings 4 // {
    gtk-application-prefer-dark-theme = 1;
  };

  # HM gtk2.nix: ~/.gtkrc-2.0 (preferXdgDirectories = false), colorScheme
  # forced to null, strings quoted, plus GTK2_RC_FILES session variable.
  gtk2Settings = mkGtkSettings 2;
  formatGtk2Option =
    n: v:
    let
      v' =
        if lib.isBool v then
          lib.boolToString v
        else if lib.isString v then
          ''"${v}"''
        else
          toString v;
    in
    "${lib.escape [ "=" ] n} = ${v'}";
  gtk2SettingsText = lib.concatMapStrings (n: "${formatGtk2Option n gtk2Settings.${n}}\n") (
    lib.attrNames gtk2Settings
  );
  gtkrcText = gtk2SettingsText + "\n";
  homeDir = osConfig.users.users.lucy.home or "/home/lucy";

  # Pre-conversion: config.stylix.image in HM (store path of the wallpaper).
  # NixOS side: osConfig.stylix.image, same "file://<image>" construction.
  stylixImage = osConfig.stylix.image or null;
  wallpaperUri =
    if stylixImage != null then
      "file://${toString stylixImage}"
    else
      "file:///run/current-system/sw/share/backgrounds/gnome/adwaita-dark.svg";
in
lib.optionalAttrs (toggles.gnomeTheme.enable or false) {
  packages = [
    font.package
    iconTheme.package
  ];
  files = {
    ".config/gtk-3.0/settings.ini".text = toIni { Settings = gtk3Settings; };
    ".config/gtk-4.0/settings.ini".text = toIni { Settings = gtk4Settings; };
    ".gtkrc-2.0".text = gtkrcText;
  };
  sessionVariables = {
    GTK2_RC_FILES = "${homeDir}/.gtkrc-2.0";
  };
  systemdUserServices = { };
  dconf = {
    "org/gnome/desktop/interface" = {
      color-scheme = "prefer-dark";
      gtk-theme = "Adwaita-dark";
      icon-theme = "Papirus-Dark";
      font-name = "Iosevka 11";
      document-font-name = "Iosevka 11";
      monospace-font-name = "Iosevka 11";
      accent-color = "pink";
      cursor-size = 24;
    };

    "org/gnome/desktop/background" = {
      picture-uri = wallpaperUri;
      picture-uri-dark = wallpaperUri;
      color-shading-type = "solid";
      primary-color = stylixColors.base00;
    };

    "org/gnome/desktop/screensaver" = {
      picture-uri = wallpaperUri;
    };

    "org/gnome/desktop/wm/preferences" = {
      titlebar-font = "Iosevka Bold 11";
      button-layout = "appmenu:minimize,maximize,close";
      action-double-click-titlebar = "toggle-maximize";
      action-middle-click-titlebar = "lower";
      action-right-click-titlebar = "menu";
      focus-mode = "click";
      resize-with-right-button = true;
    };

    "org/gnome/desktop/peripherals/mouse" = {
      accel-profile = "flat";
    };

    "org/gnome/desktop/peripherals/touchpad" = {
      tap-to-click = true;
      two-finger-scrolling-enabled = true;
    };

    "org/gnome/mutter" = {
      experimental-features = [ "scale-monitor-framebuffer" ];
    };

    "org/gnome/settings-daemon/plugins/power" = {
      sleep-inactive-ac-type = "nothing";
      sleep-inactive-battery-type = "suspend";
    };

    "org/gnome/desktop/notifications" = {
      show-in-lock-screen = false;
    };

    "org/gnome/nautilus/preferences" = {
      default-folder-viewer = "icon-view";
      migrated-gtk-settings = true;
      search-filter-time-type = "last_modified";
      show-delete-permanently = true;
      show-hidden-files = false;
      sort-directories-first = true;
    };

    "org/gnome/settings-daemon/plugins/color" = {
      night-light-enabled = true;
      night-light-temperature = 3500;
    };

    "org/gnome/console" = {
      theme-variant = "dark";
    };
  };
}
