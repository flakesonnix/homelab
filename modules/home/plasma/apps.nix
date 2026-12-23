{
  config,
  lib,
  osConfig,
  ...
}:
let
  # Declared by modules/nixos/plasma.nix; absent on hosts without Plasma.
  mac =
    osConfig.lucy.plasma.macos or {
      enable = false;
      theme = "dark";
      accent = "#0a84ff";
    };

  # Kuromi Cyberdeck palette (data/home/lucy/settings.nix), same ANSI
  # mapping as the Alacritty config so all terminals on p53 match.
  palette = {
    base00 = "22,18,27";
    base01 = "34,25,42";
    base02 = "52,35,65";
    base03 = "87,56,110";
    base04 = "141,115,168";
    base05 = "242,221,245";
    base06 = "249,240,251";
    base07 = "255,247,255";
    base08 = "255,123,176";
    base09 = "255,184,108";
    base0A = "255,157,242";
    base0B = "156,246,200";
    base0C = "125,249,255";
    base0D = "198,155,255";
    base0E = "255,125,233";
    base0F = "109,58,143";
  };

  # Konsole colorscheme format (konsole src/colorscheme/ColorScheme.cpp):
  # [General] Description/Opacity/Blur plus <Name>.Color = "r,g,b" groups.
  konsoleScheme = {
    General = {
      Description = "Cyberdeck";
      Opacity = 0.85;
      Blur = true;
    };
    Foreground.Color = palette.base05;
    ForegroundFaint.Color = palette.base04;
    ForegroundIntense.Color = palette.base06;
    Background.Color = palette.base00;
    BackgroundFaint.Color = palette.base01;
    BackgroundIntense.Color = palette.base02;
    Color0.Color = palette.base00;
    Color0Faint.Color = palette.base01;
    Color0Intense.Color = palette.base03;
    Color1.Color = palette.base08;
    Color1Faint.Color = palette.base0F;
    Color1Intense.Color = palette.base08;
    Color2.Color = palette.base0B;
    Color2Faint.Color = palette.base0F;
    Color2Intense.Color = palette.base0B;
    Color3.Color = palette.base0A;
    Color3Faint.Color = palette.base0F;
    Color3Intense.Color = palette.base0A;
    Color4.Color = palette.base0D;
    Color4Faint.Color = palette.base0F;
    Color4Intense.Color = palette.base0D;
    Color5.Color = palette.base0E;
    Color5Faint.Color = palette.base0F;
    Color5Intense.Color = palette.base0E;
    Color6.Color = palette.base0C;
    Color6Faint.Color = palette.base0F;
    Color6Intense.Color = palette.base0C;
    Color7.Color = palette.base05;
    Color7Faint.Color = palette.base04;
    Color7Intense.Color = palette.base07;
  };

  # KRunner plugin ids from `krunner --list` on the 6.7.5 build.
  krunnerOff = [
    "krunner_appstream" # Software Center
    "krunner_bookmarksrunner"
    "krunner_charrunner"
    "krunner_colors"
    "krunner_dictionary"
    "krunner_katesessions"
    "krunner_kill"
    "krunner_konsoleprofiles"
    "krunner_pimcontacts"
    "krunner_spellcheck"
    "krunner_webshortcuts"
    "browserhistory" # plasma-browser-integration
    "browsertabs"
  ];
in
{
  config = lib.mkIf mac.enable {
    xdg.mimeApps.defaultApplications = {
      "inode/directory" = "org.kde.dolphin.desktop";
      "text/plain" = "org.kde.kate.desktop";
    };

    programs.konsole = {
      enable = true;
      defaultProfile = "macOS";
      customColorSchemes.Cyberdeck = konsoleScheme;
      profiles.macOS = {
        # Iosevka 13 mirrors Alacritty; the trailing fields are KConfig's
        # font encoding (point size, weight 50 = normal, no italics).
        font = {
          name = "Iosevka";
          size = 13;
        };
        colorScheme = "Cyberdeck";
        extraConfig = {
          General = {
            # konsole src/profile/Profile.cpp property names.
            # ScrollBarPosition enum: 0=Left, 1=Right, 2=Hidden
            # (verified in libkonsoleprivate applyScrollBarPosition).
            Name = "macOS";
            TerminalMargin = 12;
            ScrollBarPosition = 2; # hidden, closest to macOS auto-hide
          };
          Appearance = {
            Font = "Iosevka,13,-1,5,50,0,0,0,0,0";
            ColorScheme = "Cyberdeck";
          };
          Scrolling.HistorySize = 10000;
        };
      };
    };

    programs.plasma = {
      # Required for activation, not a preference: plasma-manager's
      # search-plugins module writes kuriikwsfilterrc [General]
      # DefaultWebShortcut as null, which makes write_config.py raise during
      # the configure-plasma activation step. Any non-null value fixes it.
      searchPlugins.webSearchKeywords.default = "duckduckgo";

      # Dolphin: Finder-like browsing (dolphin_generalsettings.kcfg [General]).
      # Hidden files are per-view state in
      # ~/.local/share/dolphin/view_properties/global/.directory, not dolphinrc.
      configFile = {
        dolphinrc.General = {
          FilterBar = false;
          EditableUrl = false;
          ShowFullPath = false;
          GlobalViewProps = true;
          LockPanels = true;
          RenameInline = true;
          AlwaysShowTabBar = true; # Finder always shows its tab bar
          ShowSelectionToggle = false; # touch selection-mode bar, not Finder
          ShowPasteBarAfterCopying = false; # companion paste bar of the above
        };

        # Icon-only toolbars everywhere (kxmlgui src/ktoolbar.cpp reads
        # [Toolbar style]; values from plasma-workspace stylesettings.kcfg).
        kdeglobals."Toolbar style".ToolButtonStyle = "IconOnly";

        # Kate: ktexteditor src/utils/kateconfig.cpp reads
        # [KTextEditor Renderer] "Text Font"/"Color Theme" from the app config.
        # Theme names: syntax-highlighting data/themes/*.theme.
        katerc = {
          General."Startup Session" = "last";
          # Mark the group as present so KTextEditor skips its katepartrc
          # migration (kateglobal.cpp EditorPrivate::config).
          "KTextEditor Document" = {
            Encoding = "UTF-8";
            BOM = false;
          };
          "KTextEditor Renderer" = {
            "Text Font" = "Iosevka,11,-1,5,50,0,0,0,0,0";
            "Color Theme" = "Breeze Dark";
          };
        };

        # Spectacle: spectacle.kcfg [General]/[ImageSave]; action names from
        # src/ShortcutActions.cpp, component is the desktop file id.
        spectaclerc = {
          General = {
            captureOnClick = true;
            useReleaseToCapture = false;
            autoSaveImage = false;
            captureDelay = 0;
          };
          ImageSave = {
            imageSaveLocation = "file://${config.home.homeDirectory}/Pictures/Screenshots/";
            preferredImageFormat = "PNG";
          };
        };

        # KRunner: launcher plus the runners below; the rest are off.
        krunnerrc.Plugins = lib.listToAttrs (map (id: lib.nameValuePair "${id}Enabled" false) krunnerOff);

        # Notifications: macOS-style top-right banners with a 5s
        # dismiss. The settings live in plasmanotifyrc [Notifications]
        # (notificationsettings.kcfg), not plasmarc. PopupTimeout
        # 5000 is also the kcfg default; pinned so a KCM save that
        # rewrites the file shows up as a declarative diff.
        plasmanotifyrc.Notifications = {
          PopupPosition = "TopRight";
          PopupTimeout = 5000;
        };
      };

      spectacle.shortcuts = {
        launch = "Print"; # rectangular region (default launchAction)
        captureEntireDesktop = [
          "Ctrl+Print"
          "Meta+Shift+3" # macOS Cmd+Shift+3
        ];
        captureActiveWindow = "Alt+Print";
        captureRectangularRegion = "Meta+Shift+4"; # macOS Cmd+Shift+4
        # Closest Cmd+Shift+5 equivalent (screenshot options UI);
        # macOS's recording menu has no Spectacle counterpart.
        launchWithoutCapturing = "Meta+Shift+5";
      };

      krunner.shortcuts.launch = [
        "Alt+F2"
        "Alt+Space"
        "Meta"
      ];
    };
  };
}
