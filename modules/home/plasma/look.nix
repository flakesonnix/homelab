{
  lib,
  osConfig,
  pkgs,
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
  isLight = mac.theme == "light";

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

  inherit (mac) accent;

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

  # Store paths only: vertical navy -> near-black gradient with a soft centred
  # glow; a little seeded noise hides 8-bit banding without breaking
  # reproducibility.
  wallpaper = pkgs.runCommand "wallpaper-macos-dark.png" { } ''
    ${pkgs.imagemagick}/bin/magick -size 3840x2160 gradient:'#1d2747-#0b0c10' \
      \( -size 3840x2160 radial-gradient:'rgba(86,118,214,0.42)'-'rgba(0,0,0,0)' \) \
      -compose over -composite -seed 42 -attenuate 0.006 +noise Uniform -depth 8 PNG24:$out
  '';
in
{
  config = lib.mkIf mac.enable {
    # KColorSchemeManager/KCM look schemes up under
    # $XDG_DATA_HOME/color-schemes (kcolorschememanager.cpp,
    # plasma-workspace kcms/colors/colorsmodel.cpp). Both variants are
    # installed so the other one stays selectable in System Settings.
    xdg.dataFile = {
      "color-schemes/MacOSDark.colors".source = colorSchemes.MacOSDark;
      "color-schemes/MacOSLight.colors".source = colorSchemes.MacOSLight;
    };

    programs.plasma = {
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

      configFile = {
        # Shallow merge: the KDE group is defined once, with all of its keys.
        kdeglobals = {
          General.ColorScheme = schemeName;
          # KColorSchemeManager's own key; accepts the scheme name.
          UiSettings.ColorScheme = schemeName;
          Icons.Theme = iconTheme;
          KDE = {
            LookAndFeelPackage = lookAndFeel;
            widgetStyle = "Breeze";
            contrast = "4";
            # macOS double-click tolerance (KDE default is 400ms).
            DoubleClickInterval = 500;
          };
        }
        // inlinePalette;
        plasmarc.Theme.name = "default";
        # Breeze decoration without a frame border: macOS windows
        # are defined by their shadow only. `None` removes every
        # border (Tiny would still draw a ~4px frame); edges stay
        # resizable via KWin's window-edge grabbing. `BorderSizeAuto`
        # must be off for the kwinrc value to apply
        # (kwindecorationsettings.kcfg).
        kwinrc."org.kde.kdecoration2" = {
          library = "org.kde.breeze";
          theme = "Breeze";
          BorderSize = "None";
          BorderSizeAuto = false;
        };
      };

      # plasma-manager's wallpaper option is a desktop script that sets the
      # org.kde.image plugin (Image, FillMode) on every desktop.
      workspace = {
        inherit wallpaper;
        wallpaperFillMode = "preserveAspectCrop";
        # Same cursor the GTK side already uses (stylix pointerCursor
        # package, modules/home/stylix.nix) — with the KDE target off,
        # kcminputrc is the only place the Plasma session reads it.
        cursor = {
          theme = "HelloKittyPeachMilkDonut";
          size = 32;
        };
      };

      # Desktop clock widget, top-right like macOS Sonoma widgets.
      # PM wires this as a priority-2 desktopScript (addWidget), so
      # containment/applet ids are assigned by plasmashell at runtime
      # and cannot collide with the panel applets. Positions are
      # absolute logical px for p53's 1920x1080 screen: 1920 - 24px
      # margin - 320px width. The script wipes GUI-added desktop
      # widgets on each activation — declarative only.
      desktop.widgets = [
        {
          digitalClock = {
            position = {
              horizontal = 1576;
              vertical = 56;
            };
            size = {
              width = 320;
              height = 180;
            };
            screen = "all";
            date = {
              enable = true;
              format = "longDate";
              position = "belowTime";
            };
            time = {
              format = "24h";
              showSeconds = "never";
            };
            calendar.firstDayOfWeek = "monday";
            font = {
              family = "Inter";
              size = 30;
              bold = true;
            };
          };
        }
      ];
    };

    # Stylix's Qt target sets qt.style.name = "kvantum", which Home Manager
    # exports as QT_STYLE_OVERRIDE and restyles QWidget KDE apps away from
    # Breeze. With the target off the Plasma session reads style, fonts and
    # icons from kdeglobals and nothing else sets Qt environment variables.
    stylix.targets.qt.enable = lib.mkForce false;
  };
}
