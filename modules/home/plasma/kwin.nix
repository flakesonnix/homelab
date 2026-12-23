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
# homeEnv data for the former programs.plasma.kwin / input / shortcuts /
# window-rules / hotkeys / kscreenlocker attrs (plasma-manager).
#
# Texts are byte-identical to what plasma-manager's write_config.py
# produced from the evaluated p53 HM config (groups sorted, blank line
# between groups, trailing newline; no [$i]/[$e] markers — nothing set
# immutable/shellExpand). Gating (macos.enable) is done by plasma.nix.
#
# Only this module's groups are present. look.nix / apps.nix contribute
# other groups to kwinrc ([org.kde.kdecoration2] library/theme/…),
# kcminputrc ([Mouse] cursor), kdeglobals and kglobalshortcutsrc
# ([services/…] spectacle/krunner) — plasma.nix must merge those texts
# at group level (re-sorting groups and keys) before homeEnv sees them.
{
  # plasma-manager only adds packages for polonium (not enabled here).
  packages = [ ];

  files = {
    # Window management: macOS gestures/shortcuts on top of stock KWin.
    # Traffic-light buttons: X close, I minimize, A maximize on the left.
    # Effects: blur 10/2, magiclamp minimise, slide desktop switch,
    # scale open/close, translucency/wobbly/fallapart off. Virtual
    # desktops: 4 in 1 row. [Windows] ClickToFocus + Smart placement +
    # RollOverDesktops (desktopSwitching.navigationWrapping).
    ".config/kwinrc".text = ''
      [Desktops]
      Id_1=Desktop_1
      Id_2=Desktop_2
      Id_3=Desktop_3
      Id_4=Desktop_4
      Number=4
      Rows=1

      [Effect-blur]
      BlurStrength=10
      NoiseStrength=2

      [Effect-overview]
      BorderActivate=7

      [Effect-scale]
      Duration=250
      InScale=0.9
      OutScale=0.9

      [Effect-windowview]
      BorderActivate=5

      [ElectricBorders]
      BottomRight=LockScreen
      TopRight=None

      [Plugins]
      blurEnabled=true
      desktopchangeosdEnabled=false
      fadeEnabled=false
      fadedesktopEnabled=false
      fallapartEnabled=false
      glideEnabled=false
      magiclampEnabled=true
      overviewEnabled=true
      scaleEnabled=true
      slideEnabled=true
      squashEnabled=false
      translucencyEnabled=false
      windowviewEnabled=true
      wobblywindowsEnabled=false

      [Windows]
      ElectricBorders=1
      FocusPolicy=ClickToFocus
      Placement=Smart
      RollOverDesktops=true

      [org.kde.kdecoration2]
      ButtonsOnLeft=XIA
      ButtonsOnRight=
    '';

    # Input: p53 Elan touchpad/trackpoint (vendor 04f3 = 1267, product
    # 0029 = 41). Unset PM keys (LeftHanded, TapAndDrag, ScrollFactor,
    # …) were null and produced no lines; the empty [Keyboard] group
    # was likewise skipped by write_config.py.
    ".config/kcminputrc".text = ''
      [Libinput][1267][41][Elan Touchpad]
      DisableWhileTyping=true
      Enabled=true
      MiddleButtonEmulation=false
      NaturalScroll=true
      PointerAcceleration=0
      PointerAccelerationProfile=2
      ScrollMethod=1
      TapToClick=true

      [Libinput][1267][41][Elan TrackPoint]
      Enabled=true
      PointerAcceleration=0
      PointerAccelerationProfile=2
    '';

    # Only this module's key; the rest of kdeglobals belongs to look.nix.
    ".config/kdeglobals".text = ''
      [KDE]
      AnimationDurationFactor=1
    '';

    # Breeze decoration: large shadow, small (mac-sized) buttons.
    # NB: breezerc was not in plasma-manager's overrideConfig reset
    # list, so PM merged into an existing file; this static text
    # replaces it wholesale (unmanaged user keys are dropped).
    ".config/breezerc".text = ''
      [Common]
      ShadowSize=ShadowLarge

      [Windeco]
      ButtonSize=ButtonSmall
    '';

    # Shortcuts: Cmd+Tab walk, Meta+W/Ctrl+Up overview, Alt/Meta+Q close,
    # Meta+M/H minimize, Meta+F fullscreen, Ctrl+Alt+Left/Right desktop
    # switch, Meta+L lock. Values are PM's "keys<TAB>keys,," encoding
    # (literal \t in the file) and "none,," for the freed chord.
    # plasma-manager-commands.desktop is the hotkeys command below.
    ".config/kglobalshortcutsrc".text = ''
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
    '';

    # Desktop Calculator (ms120bm): always a centred floating window.
    ".config/kwinrulesrc".text = ''
      [1]
      Description=Desktop Calculator
      placement=Centered
      placementrule=2
      wmclass=ms120bm
      wmclasscomplete=true
      wmclassmatch=1

      [General]
      count=1
      rules=1
    '';

    # Autolock after 10 minutes, lock on resume; clean lockscreen
    # (persistent clock, no media controls).
    ".config/kscreenlockerrc".text = ''
      [Daemon]
      Autolock=true
      LockOnResume=true
      Timeout=10

      [Greeter][LnF][General]
      alwaysShowClock=true
      showMediaControls=false
    '';

    # HM's xdg.desktopEntries "plasma-manager-commands" (a home.packages
    # profile entry) as a data file. Exec keeps PM's systemd-cat wrapper
    # (incl. the double space from the empty extraArgs) and identifier.
    ".local/share/applications/plasma-manager-commands.desktop".text = ''
      [Desktop Entry]
      Actions=launch-konsole
      Name=Plasma Manager
      NoDisplay=true
      StartupNotify=false
      Terminal=false
      Type=Application
      Version=1.5

      [Desktop Action launch-konsole]
      Exec=${pkgs.systemd}/bin/systemd-cat --identifier=plasma-manager-commands-launch-konsole  konsole
      Name=launch-konsole
    '';
  };

  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };
}
