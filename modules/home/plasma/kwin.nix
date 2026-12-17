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
          # Restrained: noise 5 (KWin default), radius 6 of 1..15
          # (plugins/blur/blur.kcfg BlurStrength, blur_config.ui slider).
          blur = {
            enable = true;
            strength = 6;
            noiseStrength = 5;
          };
          # Genie-like minimise (macOS dock effect).
          minimization.animation = "magiclamp";
          # Horizontal push between desktops (plugins/slide/slide.kcfg).
          desktopSwitching = {
            animation = "slide";
            navigationWrapping = true;
          };
          translucency.enable = false;
          wobblyWindows.enable = false;
          fallApart.enable = false;
        };

        virtualDesktops = {
          number = 4;
          rows = 1;
        };
      };

      configFile = {
        kwinrc = {
          # kwin.kcfg [Windows]: ClickToFocus is the default; "Smart" is the
          # PlacementSmart enum value (minimal overlapping).
          Windows = {
            FocusPolicy = "ClickToFocus";
            Placement = "Smart";
          };
          Plugins = {
            # Open/close: glide + fade (scale stays off). Set directly because
            # the plasma-manager option only allows one of them at a time.
            glideEnabled = true;
            fadeEnabled = true;
            scaleEnabled = false;
            # Mission Control grid and its window-only sibling.
            overviewEnabled = true;
            windowviewEnabled = true;
            # No desktop-name banner when switching desktops.
            desktopchangeosdEnabled = false;
          };
        };

        kdeglobals.KDE.AnimationDurationFactor = 1;

        # Breeze's own decoration settings live in breezerc [Common]
        # (breezesettingsprovider.cpp opens "breezerc"). Subtle shadow; enum
        # values from kdecoration/breezesettingsdata.kcfg.
        breezerc.Common.ShadowSize = "ShadowSmall";
      };

      shortcuts = {
        # Tab box ids from src/kcms/tabbox/shortcutsettings.cpp (these two
        # are also KWin's defaults).
        kwin = {
          "Walk Through Windows" = "Alt+Tab";
          "Walk Through Windows (Reverse)" = "Alt+Shift+Tab";
          # src/plugins/overview/overvieweffect.cpp objectName "Overview"
          "Overview" = [
            "Meta+W"
            "Alt+Ctrl+Down"
          ];
          # src/useractions.cpp initShortcut ids
          "Window Close" = "Alt+Q";
          # src/virtualdesktops.cpp; rows = 1 so Up/Down are not bound
          "Switch One Desktop to the Left" = "Ctrl+Alt+Left";
          "Switch One Desktop to the Right" = "Ctrl+Alt+Right";
        };
        ksmserver."Lock Session" = [
          "Meta+L"
          "Ctrl+Alt+Escape"
        ];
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
    };
  };
}
