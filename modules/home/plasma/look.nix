{
  lib,
  pkgs,
  osConfig,
  ...
}:
let
  # Declared by modules/nixos/plasma.nix; absent on hosts without the profile.
  # No gating here: plasma.nix (A10) gates this data function on mac.enable.
  mac = osConfig.lucy.plasma.macos or { };
  isLight = (mac.theme or "dark") == "light";
  accent = mac.accent or "#0a84ff";

  schemeName = if isLight then "MacOSLight" else "MacOSDark";
  lookAndFeel = if isLight then "org.kde.breeze.desktop" else "org.kde.breezedark.desktop";
  iconTheme = if isLight then "WhiteSur-light" else "WhiteSur-dark";

  # "#rrggbb" or "r,g,b" -> [ r g b ]
  channels =
    colour:
    let
      hex = lib.removePrefix "#" colour;
    in
    if lib.hasInfix "," colour then
      map lib.toInt (lib.splitString "," colour)
    else
      map (i: lib.fromHexString (builtins.substring i 2 hex)) [
        0
        2
        4
      ];
  toStringRgb = rgb: lib.concatStringsSep "," (map (x: toString (builtins.floor (x + 0.5))) rgb);
  # "r,g,b" in KColorScheme/kdeglobals format; accepts either notation.
  toRgb = colour: toStringRgb (channels colour);
  # Linear blend; t = 0 gives a, t = 1 gives b.
  mix =
    a: b: t:
    toStringRgb (
      lib.zipListsWith (x: y: lib.max 0 (lib.min 255 (x * (1 - t) + y * t))) (channels a) (channels b)
    );

  # macOS-neutral palette in Breeze format: group -> key -> hex colour.
  # One source feeds both the .colors file and the inline kdeglobals groups.
  mkPalette =
    light:
    let
      text = if light then "#1d1d1f" else "#ececed";
      textInactive = if light then "#696970" else "#98989f";

      window = if light then "#ececec" else "#1e1e20";
      windowAlt = if light then "#dedee1" else "#2a2a2d";
      view = if light then "#f5f5f5" else "#232326";
      viewAlt = if light then "#e9e9ec" else "#2c2c30";
      button = if light then "#ffffff" else "#2c2c30";
      buttonAlt = if light then "#e6e6e9" else "#3a3a3f";
      tooltip = if light then "#f7f7f7" else "#2a2a2d";
      tooltipAlt = if light then "#e6e6e9" else "#3a3a3f";
      complementary = if light then "#e3e3e6" else "#141416";
      complementaryAlt = if light then "#d4d4d8" else "#1e1e20";

      # Links stay readable: the accent is darkened on light and lightened on
      # selection, where it sits on the accent itself.
      link = if light then mix accent "#000000" 0.15 else accent;
      selectionAlt = if light then mix accent "#ffffff" 0.25 else mix accent "#ffffff" 0.18;
      selectionLink = if light then mix accent "#ffffff" 0.55 else mix accent "#ffffff" 0.45;

      foreground = {
        DecorationFocus = accent;
        DecorationHover = accent;
        ForegroundActive = accent;
        ForegroundInactive = textInactive;
        ForegroundLink = link;
        ForegroundNegative = "#ff453a";
        ForegroundNeutral = "#ff9f0a";
        ForegroundNormal = text;
        ForegroundPositive = "#30d158";
        ForegroundVisited = if light then "#8944ab" else "#bf5af2";
      };
      onBackground =
        normal: alternate:
        {
          BackgroundNormal = normal;
          BackgroundAlternate = alternate;
        }
        // foreground;
      onSelection = {
        BackgroundNormal = accent;
        BackgroundAlternate = selectionAlt;
        DecorationFocus = accent;
        DecorationHover = accent;
        ForegroundActive = "#ffffff";
        ForegroundInactive = if light then "#f0f0f6" else "#c8cdd7";
        ForegroundLink = selectionLink;
        ForegroundNegative = "#b03745";
        ForegroundNeutral = "#c65c00";
        ForegroundNormal = "#ffffff";
        ForegroundPositive = "#176839";
        ForegroundVisited = "#ffffff";
      };
    in
    {
      inherit text textInactive;
      "Colors:Window" = onBackground window windowAlt;
      "Colors:View" = onBackground view viewAlt;
      "Colors:Button" = onBackground button buttonAlt;
      "Colors:Tooltip" = onBackground tooltip tooltipAlt;
      "Colors:Complementary" = onBackground complementary complementaryAlt;
      "Colors:Selection" = onSelection;
      # Title area; inactive swaps normal/alternate, as Breeze does.
      "Colors:Header" = onBackground window windowAlt;
      "Colors:Header][Inactive" = onBackground windowAlt window;
    };

  # Breeze-format file for one variant.
  mkColorScheme =
    light:
    let
      name = if light then "MacOSLight" else "MacOSDark";
      p = mkPalette light;
      wm = {
        activeBackground = p."Colors:Header".BackgroundNormal;
        activeForeground = p.text;
        activeBlend = p."Colors:Header".BackgroundAlternate;
        inactiveBackground = p."Colors:Header][Inactive".BackgroundNormal;
        inactiveForeground = p.textInactive;
        inactiveBlend = p."Colors:Header][Inactive".BackgroundAlternate;
      };
      groups = lib.concatStringsSep "\n\n" (
        lib.mapAttrsToList (
          group: entries:
          "[${group}]\n${lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}=${toRgb v}") entries)}"
        ) (lib.filterAttrs (_: v: builtins.isAttrs v) (p // { WM = wm; }))
      );
    in
    pkgs.writeText "${name}.colors" ''
      ${groups}

      [ColorEffects:Disabled]
      Color=56,56,56
      ColorAmount=0
      ColorEffect=0
      ContrastAmount=0.65
      ContrastEffect=1
      IntensityAmount=0.1
      IntensityEffect=2

      [ColorEffects:Inactive]
      ChangeSelectionColor=true
      Color=112,111,110
      ColorAmount=0.025
      ColorEffect=2
      ContrastAmount=0.1
      ContrastEffect=2
      Enable=false
      IntensityAmount=0
      IntensityEffect=0

      [General]
      ColorScheme=${name}
      Name=macOS ${if light then "Light" else "Dark"}
      shadeSortColumn=true

      [KDE]
      contrast=4
    '';

  colorSchemes = {
    MacOSDark = mkColorScheme false;
    MacOSLight = mkColorScheme true;
  };

  current = mkPalette isLight;

  # plasma-manager writes file -> group -> key, so only the flat colour groups
  # go inline. startplasma applies the named scheme at login, which adds the
  # nested inactive-header group; both sources describe the same palette.
  inlinePalette = (lib.filterAttrs (g: v: builtins.isAttrs v && !lib.hasInfix "][" g) current) // {
    WM = {
      activeBackground = toRgb current."Colors:Header".BackgroundNormal;
      activeForeground = toRgb current.text;
      activeBlend = toRgb current."Colors:Header".BackgroundAlternate;
      inactiveBackground = toRgb current."Colors:Header][Inactive".BackgroundNormal;
      inactiveForeground = toRgb current.textInactive;
      inactiveBlend = toRgb current."Colors:Header][Inactive".BackgroundAlternate;
    };
  };

  # plasma-manager fonts.nix/qfont.nix fontToString, for the fields used
  # here (styleHint anyStyle=5, style normal, strategy default=1, ...).
  fontToString =
    {
      family,
      pointSize,
      weight ? "normal",
    }:
    let
      weights = {
        normal = "400";
        demiBold = "600";
        bold = "700";
      };
    in
    "${family},${toString pointSize},-1,5,${
      weights.${weight} or (toString weight)
    },0,0,0,0,0,0,0,0,0,0,1";

  fonts = {
    general = {
      family = "Inter";
      pointSize = 10;
    };
    fixedWidth = {
      family = "Iosevka";
      pointSize = 11;
    };
    small = {
      family = "Inter";
      pointSize = 8;
    };
    toolbar = {
      family = "Inter";
      pointSize = 10;
    };
    menu = {
      family = "Inter";
      pointSize = 10;
    };
    windowTitle = {
      family = "Inter";
      pointSize = 10;
      # macOS titles are semibold at the same nominal size.
      weight = "demiBold";
    };
  };

  # Render group -> key -> value like plasma-manager's write_config.py on a
  # fresh/reset file: groups and keys sorted, groups separated by a blank
  # line, bool as true/false, KDE escape for \, =, [, ], control chars.
  renderIni =
    groups:
    let
      escapeIni =
        s:
        lib.replaceStrings
          [
            "\\"
            "="
            "["
            "]"
            "\n"
            "\t"
            "\r"
          ]
          [
            "\\\\"
            "\\x3d"
            "\\x5b"
            "\\x5d"
            "\\n"
            "\\t"
            "\\r"
          ]
          (toString s);
      stringify = v: if lib.isBool v then lib.boolToString v else toString v;
      nonempty = lib.filterAttrs (_: v: v != { }) groups;
    in
    lib.concatStringsSep "\n\n" (
      lib.mapAttrsToList (
        group: entries:
        let
          present = lib.filterAttrs (_: v: v != null) entries;
        in
        "[${escapeIni group}]\n"
        + lib.concatStringsSep "\n" (
          lib.mapAttrsToList (k: v: "${escapeIni k}=${escapeIni (stringify v)}") present
        )
      ) nonempty
    )
    + "\n";

  # Look-only kdeglobals groups. Shared files (kdeglobals/kwinrc/kcminputrc)
  # overlap the kwin/apps siblings: A10 must INI-merge groups, its current
  # shallow // merge would clobber these texts (see report).
  kdeglobals = {
    General = {
      ColorScheme = schemeName;
      font = fontToString fonts.general;
      fixed = fontToString fonts.fixedWidth;
      smallestReadableFont = fontToString fonts.small;
      toolBarFont = fontToString fonts.toolbar;
      menuFont = fontToString fonts.menu;
    };
    UiSettings.ColorScheme = schemeName;
    Icons.Theme = iconTheme;
    # KColorSchemeManager's own key accepts the scheme name.
    KDE = {
      LookAndFeelPackage = lookAndFeel;
      widgetStyle = "Breeze";
      contrast = "4";
      # macOS double-click tolerance (KDE default is 400ms).
      DoubleClickInterval = 500;
    };
    WM.activeFont = fontToString fonts.windowTitle;
  }
  // inlinePalette
  // {
    WM = inlinePalette.WM // {
      activeFont = fontToString fonts.windowTitle;
    };
  };

  # Breeze decoration without a frame border: macOS windows are defined by
  # their shadow only. `None` removes every border; `BorderSizeAuto` must
  # be off for the kwinrc value to apply (kwindecorationsettings.kcfg).
  kwinrc."org.kde.kdecoration2" = {
    library = "org.kde.breeze";
    theme = "Breeze";
    BorderSize = "None";
    BorderSizeAuto = false;
  };

  # Cursor: PM writes Mouse.cursorSize here and marks cursorTheme
  # persistent (owned by its apply_themes startup script, dropped below).
  # Rendered statically so the theme survives without that script; this is
  # the one intentional deviation from a fresh write_config.py rendering,
  # which contains cursorSize only and gains cursorTheme after first login.
  kcminputrc.Mouse = {
    cursorSize = 32;
    cursorTheme = "HelloKittyPeachMilkDonut";
  };
in
{
  # No packages: plasma-manager adds none for look attrs (fonts/icons/cursor
  # packages come from NixOS fonts/systemPackages and stylix, not PM/HM).
  packages = [ ];

  files = {
    ".config/kdeglobals".text = renderIni kdeglobals;
    ".config/plasmarc".text = renderIni {
      Theme.name = "default";
    };
    ".config/kwinrc".text = renderIni kwinrc;
    ".config/kcminputrc".text = renderIni kcminputrc;

    # Desktop scripts (wallpaper + digital-clock widget + cursor theme),
    # replicated from plasma-manager's generated files (run via the shared
    # run_all.sh autostart runner emitted by panels.nix). Texts are the
    # byte-identical baseline plasma-manager generated for this config.
    ".local/share/plasma-manager/data/desktop_script_wallpaper_picture.js".text = ''
      let allDesktops = desktops();
      for (const desktop of allDesktops) {
          desktop.wallpaperPlugin = "org.kde.image";
          desktop.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
          let image = "file:///nix/store/kn8hg1gj6kz68sl6ih1icy5zxv9vvfxi-wallpaper-macos-dark.png";
          if (image) {
            desktop.writeConfig("Image", image);
          }
          desktop.writeConfig("FillMode", "2");
      }
    '';
    ".local/share/plasma-manager/scripts/3_desktop_script_wallpaper_picture.sh" = {
      mode = "copy";
      permissions = "0755";
      text = ''
        #!/bin/sh
        last_update="$(sha256sum /home/lucy/.local/share/plasma-manager/data/desktop_script_wallpaper_picture.js)"
        last_update_file=/home/lucy/.local/share/plasma-manager/last_run_desktop_script_wallpaper_picture
        if [ -f "$last_update_file" ]; then
          stored_last_update=$(cat "$last_update_file")
        fi

        if ! [ "$last_update" = "$stored_last_update" ]; then
          echo "Running script: desktop_script_wallpaper_picture"
          success=1
          trap 'success=0' ERR

        qdbus org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$(cat /home/lucy/.local/share/plasma-manager/data/desktop_script_wallpaper_picture.js)"


          if [ $success -eq 1 ]; then
            echo "$last_update" > "$last_update_file"

          fi
        fi
      '';
    };
    ".local/share/plasma-manager/data/desktop_script_set_desktop_widgets.js".text = ''
      // Desktop widgets
      let allDesktops = desktops();

      // Remove all desktop widgets
      allDesktops.forEach((desktop) => {
        desktop.widgets().forEach((widget) => {
          widget.remove();
        });
      });

      const desktopWidgets = {};
      for (const desktop of allDesktops.filter(d => true)) {
        desktopWidgets["org.kde.plasma.digitalclock"] = desktop.addWidget("org.kde.plasma.digitalclock", 1576, 56, 320, 180);
        var w = desktopWidgets["org.kde.plasma.digitalclock"];
      w.currentConfigGroup = ["Appearance"];
      w.writeConfig("autoFontAndSize", false);
      w.writeConfig("boldText", true);
      w.writeConfig("dateDisplayFormat", 2);
      w.writeConfig("dateFormat", "longDate");
      w.writeConfig("firstDayOfWeek", 1);
      w.writeConfig("fontFamily", "Inter");
      w.writeConfig("fontSize", 30);
      w.writeConfig("fontWeight", 50);
      w.writeConfig("showDate", true);
      w.writeConfig("showSeconds", 0);
      w.writeConfig("use24hFormat", 2);


      }
    '';
    ".local/share/plasma-manager/scripts/2_desktop_script_set_desktop_widgets.sh" = {
      mode = "copy";
      permissions = "0755";
      text = ''
        #!/bin/sh
        last_update="$(sha256sum /home/lucy/.local/share/plasma-manager/data/desktop_script_set_desktop_widgets.js)"
        last_update_file=/home/lucy/.local/share/plasma-manager/last_run_desktop_script_set_desktop_widgets
        if [ -f "$last_update_file" ]; then
          stored_last_update=$(cat "$last_update_file")
        fi

        if ! [ "$last_update" = "$stored_last_update" ]; then
          echo "Running script: desktop_script_set_desktop_widgets"
          success=1
          trap 'success=0' ERR

        qdbus org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$(cat /home/lucy/.local/share/plasma-manager/data/desktop_script_set_desktop_widgets.js)"


          if [ $success -eq 1 ]; then
            echo "$last_update" > "$last_update_file"

          fi
        fi
      '';
    };
    ".local/share/plasma-manager/scripts/1_script_apply_themes.sh" = {
      mode = "copy";
      permissions = "0755";
      text = ''
        #!/bin/sh
        last_update="$(sha256sum $0)"
        last_update_file=/home/lucy/.local/share/plasma-manager/last_run_script_apply_themes
        if [ -f "$last_update_file" ]; then
          stored_last_update=$(cat "$last_update_file")
        fi

        if ! [ "$last_update" = "$stored_last_update" ]; then
          echo "Running script: script_apply_themes"
          success=1
          trap 'success=0' ERR


        plasma-apply-cursortheme HelloKittyPeachMilkDonut --size 32



          if [ $success -eq 1 ]; then
            echo "$last_update" > "$last_update_file"

          fi
        fi
      '';
    };

    # KColorSchemeManager/KCM look schemes up under
    # $XDG_DATA_HOME/color-schemes. Both variants are installed so the
    # other one stays selectable in System Settings.
    ".local/share/color-schemes/MacOSDark.colors".source = colorSchemes.MacOSDark;
    ".local/share/color-schemes/MacOSLight.colors".source = colorSchemes.MacOSLight;
  };

  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };

  # workspace.wallpaper/desktop.widgets/cursor.theme desktopScripts were
  # recovered above as static files (previously dropped). stylix.targets.qt
  # .enable=false is handled by the stylix subsystem's stylixNixos (NixOS qt
  # target kept disabled there).
}
