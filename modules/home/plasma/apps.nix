{
  lib,
  pkgs,
  wrappers,
  osConfig,
  toggles,
  stylixColors,
  frameworkLib,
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

  homeDir = osConfig.users.users.lucy.home or "/home/lucy";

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

  # Konsole profile, rendered exactly as plasma-manager's konsole module
  # did: lib.generators.toINI of (defaults // extraConfig), where the
  # extraConfig Appearance.Font overrides the generated "Iosevka,13".
  konsoleProfileText = lib.generators.toINI { } (
    lib.recursiveUpdate
      {
        General = {
          Name = "macOS";
          Parent = "FALLBACK/";
        };
        Appearance = {
          Font = "Iosevka,13";
          ColorScheme = "Cyberdeck";
        };
      }
      {
        General = {
          # konsole src/profile/Profile.cpp property names.
          # ScrollBarPosition enum: 0=Left, 1=Right, 2=Hidden
          # (verified in libkonsoleprivate applyScrollBarPosition).
          Name = "macOS";
          TerminalMargin = 12;
          ScrollBarPosition = 2; # hidden, closest to macOS auto-hide
        };
        Appearance = {
          # Iosevka 13 mirrors Alacritty; the trailing fields are KConfig's
          # font encoding (point size, weight 50 = normal, no italics).
          Font = "Iosevka,13,-1,5,50,0,0,0,0,0";
          ColorScheme = "Cyberdeck";
        };
        Scrolling.HistorySize = 10000;
      }
  );

  # Same generator plasma-manager used for customColorSchemes
  # (pkgs.formats.ini), so the file content is unchanged.
  konsoleColorschemeSource =
    (pkgs.formats.ini { }).generate "konsole-Cyberdeck.colorscheme"
      konsoleScheme;

  # --- KConfig rendering -------------------------------------------------
  # Replicates plasma-manager's script/write_config.py for the values
  # used here (all immutable=false, shellExpand=false, no $i marking):
  # groups sorted by their "/"-split components and rendered nested as
  # [a][b], keys sorted, null values dropped, empty groups dropped,
  # blank line between groups, single trailing newline, KConfig
  # escaping (\n \t \r \\, = [ ] as \xNN, leading/trailing space as \s).
  escapeKChar =
    c:
    if c == "\n" then
      "\\n"
    else if c == "\t" then
      "\\t"
    else if c == "\r" then
      "\\r"
    else if c == "\\" then
      "\\\\"
    else if c == "=" then
      "\\x3d"
    else if c == "[" then
      "\\x5b"
    else if c == "]" then
      "\\x5d"
    else
      c;

  escapeK =
    s:
    let
      chars = lib.stringToCharacters s;
      escaped = map escapeKChar chars;
      withFirst =
        if chars == [ ] then
          [ ]
        else if lib.head chars == " " then
          [ "\\s" ] ++ lib.tail escaped
        else
          escaped;
      withLast =
        if chars == [ ] then
          [ ]
        else if builtins.length chars < 2 then
          withFirst
        else if lib.last chars == " " then
          lib.init withFirst ++ [ "\\s" ]
        else
          withFirst;
    in
    lib.concatStrings withLast;

  renderScalar =
    v:
    if lib.isBool v then
      lib.boolToString v
    else if lib.isInt v || lib.isFloat v then
      toString v
    else if builtins.isString v then
      escapeK v
    else
      throw "plasma/apps: unsupported KConfig scalar ${builtins.toJSON v}";

  renderKConfigFile =
    groups:
    let
      cleaned = lib.mapAttrs (_g: entries: lib.filterAttrs (_k: v: v != null) entries) groups;
      present = lib.filterAttrs (_g: entries: entries != { }) cleaned;
      groupNames = lib.sort (a: b: lib.splitString "/" a < lib.splitString "/" b) (lib.attrNames present);
      renderGroup =
        g:
        "[${lib.concatStringsSep "][" (map escapeK (lib.splitString "/" g))}]\n"
        + lib.concatStringsSep "\n" (
          map (k: "${escapeK k}=${renderScalar present.${g}.${k}}") (lib.attrNames present.${g})
        );
    in
    if groupNames == [ ] then "" else lib.concatStringsSep "\n\n" (map renderGroup groupNames) + "\n";

  # Dolphin: Finder-like browsing (dolphin_generalsettings.kcfg [General]).
  dolphinrcData = {
    General = {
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
  };

  # Kate: ktexteditor src/utils/kateconfig.cpp reads
  # [KTextEditor Renderer] "Text Font"/"Color Theme" from the app config.
  katercData = {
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
  spectaclercData = {
    General = {
      captureOnClick = true;
      useReleaseToCapture = false;
      autoSaveImage = false;
      captureDelay = 0;
    };
    ImageSave = {
      imageSaveLocation = "file://${homeDir}/Pictures/Screenshots/";
      preferredImageFormat = "PNG";
    };
  };

  krunnerrcData = {
    Plugins = lib.listToAttrs (map (id: lib.nameValuePair "${id}Enabled" false) krunnerOff);
  };

  # Notifications: macOS-style top-right banners with a 5s dismiss.
  plasmanotifyrcData = {
    Notifications = {
      PopupPosition = "TopRight";
      PopupTimeout = 5000;
    };
  };

  # programs.plasma.searchPlugins.webSearchKeywords: only .default was
  # set here ("duckduckgo" -- required non-null so write_config.py does
  # not raise on the kuriikwsfilterrc entry); the rest are that module's
  # defaults (enable=true, delimiter=":", preferred=[], usePreferredOnly=false).
  kuriikwsfilterrcData = {
    General = {
      DefaultWebShortcut = "duckduckgo";
      EnableWebShortcuts = true;
      KeywordDelimiter = ":";
      PreferredWebShortcuts = "";
      UsePreferredWebShortcutsOnly = false;
    };
  };

  # programs.konsole (plasma-manager module): defaultProfile only; its
  # UiSettings.ColorScheme key was absent (empty group, dropped by the
  # writer) because ui.colorScheme was unset.
  konsolercData = {
    "Desktop Entry" = {
      DefaultProfile = "macOS.profile";
    };
  };

  # Shared files: kdeglobals (bulk owned by look.nix: palette/fonts/icons;
  # apps adds only [Toolbar style] ToolButtonStyle, kwin adds
  # KDE.AnimationDurationFactor) and kglobalshortcutsrc (kwin/ksmserver/
  # plasmashell groups owned by kwin.nix, hotkeys group from kwin.nix;
  # apps adds the two [services][...] groups below). plasma.nix merges
  # child `files` with shallow // and apps is last, so emitting only the
  # apps slice here would shadow the siblings' content. These are
  # therefore the full pre-edit baseline texts (write_config.py output
  # on a fresh file), byte-identical; the apps-only slices are also
  # exported as `plasmaConfigFile` below for a future deep-merge parent.
  # NOTE: the kdeglobals palette text is specific to the p53 dark theme /
  # default accent from look.nix; if look changes theme/accent, re-capture.
  kdeglobalsText = ''
    [Colors:Button]
    BackgroundAlternate=#3a3a3f
    BackgroundNormal=#2c2c30
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [Colors:Complementary]
    BackgroundAlternate=#1e1e20
    BackgroundNormal=#141416
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [Colors:Header]
    BackgroundAlternate=#2a2a2d
    BackgroundNormal=#1e1e20
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [Colors:Selection]
    BackgroundAlternate=54,154,255
    BackgroundNormal=#0a84ff
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#ffffff
    ForegroundInactive=#c8cdd7
    ForegroundLink=120,187,255
    ForegroundNegative=#b03745
    ForegroundNeutral=#c65c00
    ForegroundNormal=#ffffff
    ForegroundPositive=#176839
    ForegroundVisited=#ffffff

    [Colors:Tooltip]
    BackgroundAlternate=#3a3a3f
    BackgroundNormal=#2a2a2d
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [Colors:View]
    BackgroundAlternate=#2c2c30
    BackgroundNormal=#232326
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [Colors:Window]
    BackgroundAlternate=#2a2a2d
    BackgroundNormal=#1e1e20
    DecorationFocus=#0a84ff
    DecorationHover=#0a84ff
    ForegroundActive=#0a84ff
    ForegroundInactive=#98989f
    ForegroundLink=#0a84ff
    ForegroundNegative=#ff453a
    ForegroundNeutral=#ff9f0a
    ForegroundNormal=#ececed
    ForegroundPositive=#30d158
    ForegroundVisited=#bf5af2

    [General]
    ColorScheme=MacOSDark
    fixed=Iosevka,11,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
    font=Inter,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
    menuFont=Inter,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
    smallestReadableFont=Inter,8,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
    toolBarFont=Inter,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1

    [Icons]
    Theme=WhiteSur-dark

    [KDE]
    AnimationDurationFactor=1
    DoubleClickInterval=500
    LookAndFeelPackage=org.kde.breezedark.desktop
    contrast=4
    widgetStyle=Breeze

    [Toolbar style]
    ToolButtonStyle=IconOnly

    [UiSettings]
    ColorScheme=MacOSDark

    [WM]
    activeBackground=30,30,32
    activeBlend=42,42,45
    activeFont=Inter,10,-1,5,600,0,0,0,0,0,0,0,0,0,0,1
    activeForeground=236,236,237
    inactiveBackground=42,42,45
    inactiveBlend=30,30,32
    inactiveForeground=152,152,159
  '';

  kglobalshortcutsrcText = ''
    [ksmserver]
    Lock Session=Meta+L\tCtrl+Alt+Escape\tMeta+Ctrl+Q,,

    [kwin]
    Overview=Meta+W\tAlt+Ctrl+Down\tCtrl+Up,,
    Switch One Desktop to the Left=Ctrl+Alt+Left,,
    Switch One Desktop to the Right=Ctrl+Alt+Right,,
    Walk Through Windows=Alt+Tab\tMeta+Tab,,
    Walk Through Windows (Reverse)=Alt+Shift+Tab\tMeta+Shift+Tab,,
    Window Close=Alt+Q\tMeta+Q,,
    Window Fullscreen=Meta+F,,
    Window Minimize=Meta+M\tMeta+H\tMeta+PgDown,,

    [plasma-manager-commands.desktop]
    _k_friendly_name=Plasma Manager
    launch-konsole=Alt+Return,,Launch Konsole

    [plasmashell]
    manage activities=none,,

    [services][org.kde.krunner.desktop]
    _launch=Alt+F2\tAlt+Space\tMeta

    [services][org.kde.spectacle.desktop]
    ActiveWindowScreenShot=Alt+Print
    FullScreenScreenShot=Ctrl+Print\tMeta+Shift+3
    OpenWithoutScreenshot=Meta+Shift+5
    RectangularRegionScreenShot=Meta+Shift+4
    _launch=Print
  '';
in
lib.optionalAttrs (mac.enable or false) {
  # HM installed no packages for apps.nix: programs.konsole.enable and
  # the spectacle/krunner/searchPlugins settings add none (konsole is a
  # NixOS systemPackage; verified against the pre-edit home.packages).
  packages = [ ];

  files = {
    ".config/dolphinrc".text = renderKConfigFile dolphinrcData;
    ".config/katerc".text = renderKConfigFile katercData;
    ".config/kdeglobals".text = kdeglobalsText;
    ".config/kglobalshortcutsrc".text = kglobalshortcutsrcText;
    ".config/konsolerc".text = renderKConfigFile konsolercData;
    ".config/krunnerrc".text = renderKConfigFile krunnerrcData;
    ".config/kuriikwsfilterrc".text = renderKConfigFile kuriikwsfilterrcData;
    ".config/plasmanotifyrc".text = renderKConfigFile plasmanotifyrcData;
    ".config/spectaclerc".text = renderKConfigFile spectaclercData;
    ".local/share/konsole/Cyberdeck.colorscheme".source = konsoleColorschemeSource;
    ".local/share/konsole/macOS.profile".text = konsoleProfileText;
  };

  # Apps-only slices of the shared files above, in evaluated
  # programs.plasma.configFile shape (values after plasma-manager's
  # shortcut joining: keys tab-joined, services group unsuffixed).
  # Not consumed by homeEnv/plasma.nix today; exported so the parent can
  # switch to a deep KConfig merge and drop the full texts above.
  # Icon-only toolbars everywhere (apps slice of kdeglobals).
  plasmaConfigFile = {
    kdeglobals."Toolbar style".ToolButtonStyle = "IconOnly";
    kglobalshortcutsrc = {
      "services/org.kde.krunner.desktop" = {
        _launch = "Alt+F2\tAlt+Space\tMeta";
      };
      "services/org.kde.spectacle.desktop" = {
        _launch = "Print"; # rectangular region (default launchAction)
        ActiveWindowScreenShot = "Alt+Print";
        FullScreenScreenShot = "Ctrl+Print\tMeta+Shift+3";
        OpenWithoutScreenshot = "Meta+Shift+5";
        RectangularRegionScreenShot = "Meta+Shift+4";
      };
    };
  };
}
