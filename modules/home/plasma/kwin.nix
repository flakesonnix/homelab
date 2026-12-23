{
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
in
{
  # Window management: macOS gestures/shortcuts on top of stock KWin.
  # `library`, `theme` and `borderSize` under [org.kde.kdecoration2] belong
  # to look.nix; everything else in kwinrc is set here.
  config = lib.mkIf mac.enable {
    programs.plasma = {
      # Traffic-light order: close, minimize, maximize on the left.
      # Button letters: kwin src/decorations/settings.cpp s_buttonNames
      # (X close, I minimize, A maximize); key is ButtonsOnLeft/Right.
      kwin = {
        titlebarButtons = {
          left = [
            "close"
            "minimize"
            "maximize"
          ];
          right = [ ];
        };

        effects = {
          # Frosted, clean: strength 10 of 1..15, noise 2 of 0..14
          # (PM modules/kwin.nix ranges -> Effect-blur group).
          blur = {
            enable = true;
            strength = 10;
            noiseStrength = 2;
          };
          # Genie-like minimise (macOS dock effect).
          minimization.animation = "magiclamp";
          # Horizontal push between desktops (plugins/slide/slide.kcfg).
          desktopSwitching = {
            animation = "slide";
            navigationWrapping = true;
          };
          # macOS zoom on open/close. PM models open/close as one
          # enum (fade|glide|scale|off) and writes all three Plugins
          # booleans itself; hand-setting them here would collide.
          # Scale params live in Effect-scale below (PM exposes none).
          windowOpenClose.animation = "scale";
          # OFF: translucency would fade windows to MoveResize=80%
          # opacity while dragging; macOS keeps them opaque.
          translucency.enable = false;
          wobblyWindows.enable = false;
          fallApart.enable = false;
        };

        virtualDesktops = {
          number = 4;
          rows = 1;
        };
      };

      # Input: macOS feel. PM input.nix writes per-device Libinput
      # sections to kcminputrc; identity = p53 /proc/bus/input/devices.
      # No generic/wildcard mouse entry exists — an external mouse
      # needs its own mice item with its device identity.
      input = {
        touchpads = [
          {
            enable = true;
            name = "Elan Touchpad";
            vendorId = "04f3";
            productId = "0029";
            naturalScroll = true;
            tapToClick = true;
            scrollMethod = "twoFingers";
            pointerSpeed = 0;
            accelerationProfile = "default"; # adaptive, not flat
            disableWhileTyping = true;
            middleButtonEmulation = false; # true costs +50ms click latency (PM desc)
            # scrollSpeed omitted: unset keeps the KDE default 0.3.
          }
        ];
        mice = [
          {
            # TrackPoint is mouse-class libinput on p53 (same IDs).
            enable = true;
            name = "Elan TrackPoint";
            vendorId = "04f3";
            productId = "0029";
            acceleration = 0;
            accelerationProfile = "default"; # adaptive, not flat
          }
        ];
      };

      configFile = {
        kwinrc = {
          # kwin.kcfg [Windows]: ClickToFocus is the default; "Smart" is the
          # PlacementSmart enum value (minimal overlapping).
          Windows = {
            FocusPolicy = "ClickToFocus";
            Placement = "Smart";
            ElectricBorders = 1; # gate for hot corners below (default 0)
          };
          Plugins = {
            # Open/close booleans (glide/fade/scale) are owned by
            # effects.windowOpenClose above; only these remain here.
            # Mission Control grid and its window-only sibling.
            overviewEnabled = true;
            windowviewEnabled = true;
            # No desktop-name banner when switching desktops.
            desktopchangeosdEnabled = false;
          };
          # Scale tuning (scale effect config/main.xml + main.js):
          # defaults InScale=OutScale=0.8, Duration=200ms. 0.9/250ms
          # is the subtler, macOS-paced zoom.
          "Effect-scale" = {
            InScale = 0.9;
            OutScale = 0.9;
            Duration = 250;
          };
          # Hot corners, builtin actions (libkwin electricBorderAction
          # spellings; "Overview"/"Present Windows" are NOT valid here
          # and parse to None).
          ElectricBorders = {
            BottomRight = "LockScreen";
            TopRight = "None"; # no Notification-Center equivalent
          };
          # Effect-action corners (KCM Effect-%1/BorderActivate storage;
          # border enum Top=0..TopLeft=7). Confirm once via the Screen
          # Edges KCM if they do not take effect.
          # Plain ints: PM configFile values are scalars; KWin reads
          # a single "7" as the one-element border list.
          "Effect-overview".BorderActivate = 7; # TopLeft: Mission Control
          "Effect-windowview".BorderActivate = 5; # BottomLeft: per-app grid
        };

        kdeglobals.KDE.AnimationDurationFactor = 1;

        # Breeze's own decoration settings live in breezerc [Common]
        # (breezesettingsprovider.cpp opens "breezerc"). Large soft
        # shadow like macOS (Breeze default; Small was too tight);
        # enum values from breeze-decoration.kcfg.
        breezerc.Common.ShadowSize = "ShadowLarge";
        # [Windeco] is Breeze's default-settings group and ButtonSize
        # is not mask-gated, so this is global: ButtonSmall (1.5x
        # gridUnit) vs the 2x default gives mac-sized traffic lights.
        breezerc.Windeco.ButtonSize = "ButtonSmall";
      };

      shortcuts = {
        # Tab box ids from src/kcms/tabbox/shortcutsettings.cpp (these two
        # are also KWin's defaults).
        kwin = {
          # Cmd+Tab muscle memory: Meta+Tab is KWin's own default
          # secondary here (Alt+Tab stays primary). This is the
          # window tab-box walk, not macOS MRU app-switching.
          "Walk Through Windows" = [
            "Alt+Tab"
            "Meta+Tab"
          ];
          "Walk Through Windows (Reverse)" = [
            "Alt+Shift+Tab"
            "Meta+Shift+Tab"
          ];
          # src/plugins/overview/overvieweffect.cpp objectName "Overview"
          "Overview" = [
            "Meta+W"
            "Alt+Ctrl+Down"
            "Ctrl+Up" # macOS Mission Control chord (Meta+Up is Quick Tile)
          ];
          # src/useractions.cpp initShortcut ids. Cmd+Q closes the
          # window here; apps that intercept it themselves still win.
          "Window Close" = [
            "Alt+Q"
            "Meta+Q"
          ];
          # Cmd+M / Cmd+H. Meta+PgDown keeps KWin's upstream default
          # (a PM list replaces all current keys, so omitting it
          # would silently drop it).
          "Window Minimize" = [
            "Meta+M"
            "Meta+H"
            "Meta+PgDown"
          ];
          "Window Fullscreen" = "Meta+F";
          # src/virtualdesktops.cpp; rows = 1 so Up/Down are not bound
          "Switch One Desktop to the Left" = "Ctrl+Alt+Left";
          "Switch One Desktop to the Right" = "Ctrl+Alt+Right";
        };
        ksmserver."Lock Session" = [
          "Meta+L"
          "Ctrl+Alt+Escape"
          "Meta+Ctrl+Q" # macOS Cmd+Ctrl+Q
        ];
        # Prerequisite for Meta+Q as Window Close: free the chord from
        # plasmashell's activity switcher ([] renders as none).
        plasmashell."manage activities" = [ ];
      };

      # Desktop Calculator: always a centred floating window.
      # `placement` is a force rule (src/rules.h ForceRule) written as the
      # string from src/placement.cpp policyToString.
      window-rules = [
        {
          description = "Desktop Calculator";
          match.window-class = {
            value = "ms120bm";
            type = "exact";
          };
          apply.placement = {
            value = "Centered";
            apply = "force";
          };
        }
      ];
    };

    programs.plasma.hotkeys.commands."launch-konsole" = {
      comment = "Launch Konsole";
      key = "Alt+Return";
      command = "konsole";
    };

    # Autolock after 10 minutes (dwl uses swayidle/swaylock at 5 minutes; that
    # setup stays dwl-only). Plasma's own kscreenlocker does the locking.
    programs.plasma.kscreenlocker = {
      autoLock = true;
      timeout = 10;
      lockOnResume = true;
      # Clean macOS-style lockscreen: persistent big clock, no media
      # controls. Wallpaper stays unset, so the greeter automatically
      # uses (and blurs) the desktop wallpaper from look.nix.
      appearance = {
        alwaysShowClock = true;
        showMediaControls = false;
      };
    };
  };
}
