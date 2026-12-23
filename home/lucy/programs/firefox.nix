{
  config,
  lib,
  pkgs,
  frameworkLib,
  wrappers,
  ...
}:
let
  theme = frameworkLib.theme.fromStylix config;
  inherit (theme) colors;
  ca = pkgs.callPackage ../../../pkgs/lucy-ca { };
  # No flags/env/nativeMessagingHosts to preserve (none existed in this
  # file). HM detects a reconfigurable Firefox package by `cfg` in
  # `lib.functionArgs package.override` and only then applies policies,
  # pkcs11Modules, and configPath (appDataDir) via that override. The
  # generic wrapPackage override (a single `overrideArgs` parameter)
  # fails that check, so HM would warn and silently drop policies and
  # the legacy configPath below. Mirror the nixpkgs wrapper's override
  # signature (functor + __functionArgs, as lib.makeOverridable does)
  # so HM's function-style override call reaches pkgs.firefox.override
  # and the result is re-wrapped. HM profile/policy management stays
  # HM's; this only swaps the underlying package.
  wrapFirefox =
    package:
    wrappers.lib.wrapPackage {
      inherit
        pkgs
        package
        ;
    };
  firefox = (wrapFirefox pkgs.firefox) // {
    override = {
      __functor = _: args: wrapFirefox (pkgs.firefox.override args);
      __functionArgs = lib.functionArgs pkgs.firefox.override;
    };
  };
in
{
  config = lib.mkIf config.programs.firefox.enable {
    programs.firefox = {
      package = firefox;
      # Firefox launched from the existing nix profile still uses the legacy
      # directory. Keep the populated profile rather than creating an empty one.
      configPath = ".mozilla/firefox";
      # Public trust anchor only; the private CA key stays on mireo.
      # The shared NixOS module also sets the higher-priority system policy.
      policies.Certificates.Install = [ "${ca}/${ca.certificateFile}" ];
      profiles.${config.home.username} = {
        name = "default";
        path = "v521bqb2.default-1791635253675";
        isDefault = true;
        settings = {
          # Mozilla still handles the account; mireo stores encrypted Sync data.
          # Disconnect an existing Sync account before changing its endpoint.
          "identity.sync.tokenserver.uri" = "https://fxsync.home.arpa/1.0/sync/1.5";
          "browser.compactmode.show" = false;
          "browser.newtabpage.enabled" = false;
          "browser.startup.homepage" = "about:blank";
          "browser.tabs.inTitlebar" = 1;
          "browser.toolbars.bookmarks.visibility" = "never";
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "browser.uidensity" = 0;
          "sidebar.revamp" = false;
          "sidebar.verticalTabs" = false;
          "browser.download.useDownloadDir" = false;
          "browser.download.autohideButton" = false;
          "browser.download.always_ask_before_handling_new_types" = true;
          "browser.shell.checkDefaultBrowser" = false;
          "browser.startup.page" = lib.mkDefault 0;
          "browser.tabs.closeWindowWithLastTab" = false;
          "browser.tabs.loadDivertedInBackground" = true;
          "browser.link.open_newwindow" = 3;
          "browser.urlbar.showSearchSuggestionsFirst" = false;
          "browser.urlbar.autoFill" = false;

          # macOS-smooth scrolling. WebRender is default-on; the gfx
          # pin is only a force-on guard against blocklisting.
          "general.smoothScroll" = true;
          "mousewheel.min_line_scroll_amount" = 3;
          "apz.overscroll.enabled" = true; # elastic rubber-band overscroll
          "gfx.webrender.all" = true;

          # Kein VAAPI-Backend auf dieser Kiste (NVIDIA proprietär ohne
          # nvidia-vaapi-driver): true lässt den HW-Decoder scheitern und
          # YouTube-Videos spielen nicht (Seite lädt, Video steht).
          "media.ffmpeg.vaapi.enabled" = false;

          "privacy.donottrackheader.enabled" = true;
          "privacy.trackingprotection.enabled" = true;
          "privacy.trackingprotection.socialtracking.enabled" = true;
          "network.cookie.cookieBehavior" = 1;
          "permissions.default.camera" = 2;
          "permissions.default.microphone" = 2;
          "permissions.default.geo" = 2;
          "permissions.default.notification" = 2;
        };
        userChrome = ''
          /* A soft Cyberdeck shell over native Firefox: tab cards and an inset
             navigation panel, without reordering or hiding any controls. */
          :root {
            color-scheme: dark !important;
            --lucy-surface: color-mix(in srgb, ${colors.base00} 88%, ${colors.base01});
            --lucy-surface-raised: color-mix(in srgb, ${colors.base00} 64%, ${colors.base01});
            --lucy-border: color-mix(in srgb, ${colors.base01} 65%, transparent);
            --toolbox-background-color: ${colors.base00} !important;
            --toolbox-background-color-inactive: ${colors.base00} !important;
            --toolbox-text-color: ${colors.base05} !important;
            --toolbox-text-color-inactive: ${colors.base05} !important;
            --toolbar-color-scheme: dark !important;
            --toolbar-background-color: var(--lucy-surface) !important;
            --toolbar-text-color: ${colors.base05} !important;
            --toolbar-field-background-color: ${colors.base00} !important;
            --toolbar-field-background-color-focus: ${colors.base00} !important;
            --toolbar-field-text-color: ${colors.base05} !important;
            --toolbar-field-text-color-focus: ${colors.base05} !important;
            --toolbar-field-border-color: var(--lucy-border) !important;
            --toolbar-field-border-color-focus: ${colors.base0D} !important;
            --toolbarbutton-border-radius: 10px !important;
            --toolbarbutton-background-color-hover: var(--lucy-surface-raised) !important;
            --tab-background-color: var(--lucy-surface) !important;
            --tab-background-color-hover: var(--lucy-surface-raised) !important;
            --tab-background-color-selected: var(--lucy-surface-raised) !important;
            --tab-text-color: ${colors.base05} !important;
            --tab-text-color-hover: ${colors.base05} !important;
            --tab-text-color-selected: ${colors.base05} !important;
            --tab-border-radius: 12px !important;
            --tab-margin-block: 6px !important;
            --tab-border: 1px solid !important;
            --tab-border-color: var(--lucy-border) !important;
            --tab-border-color-hover: ${colors.base0D}66 !important;
            --tab-border-color-selected: ${colors.base0D}88 !important;
            --tab-outline-offset: -1px !important;
            --tab-box-shadow-selected: inset 0 -2px ${colors.base0D}aa,
              0 2px 8px ${colors.base00}66 !important;
            --toolbarbutton-icon-fill: ${colors.base05} !important;
            --urlbar-border-radius: 12px !important;
            --urlbarview-border-radius: 14px !important;
            --urlbar-inner-border-radius: 8px !important;
            --panel-background-color: var(--lucy-surface) !important;
            --panel-text-color: ${colors.base05} !important;
            --panel-border-color: var(--lucy-border) !important;
            --panel-separator-color: var(--lucy-border) !important;
            --panel-border-radius: 16px !important;
            --panel-menuitem-border-radius: 9px !important;
            --popup-border-radius: 14px !important;
            --focus-outline-color: ${colors.base0D} !important;
          }

          #TabsToolbar {
            padding-inline: 4px !important;
          }

          .tabbrowser-tab[selected] .tab-label {
            font-weight: 600 !important;
          }

          /* Only decorate normal windows; leave fullscreen, popups and toolbar
             customization to Firefox so the frame cannot leave gaps or clip UI. */
          :root:not([inFullscreen], [inDOMFullscreen], [chromehidden~="toolbar"], [customizing]) #nav-bar {
            margin: 2px 8px 8px !important;
            padding-block: 3px !important;
            padding-inline: 4px !important;
            border: 1px solid var(--lucy-border) !important;
            border-radius: 16px !important;
            box-shadow: 0 3px 12px ${colors.base00}66 !important;
          }

          #statuspanel-label {
            background-color: var(--lucy-surface) !important;
            color: ${colors.base05} !important;
            border-color: var(--lucy-border) !important;
            border-radius: 0 10px 0 0 !important;
          }
        '';
      };
    };

    # Firefox owns the registry: retain its StoreID and the other local profiles.
    home.file."${config.programs.firefox.configPath}/profiles.ini".enable = false;

    stylix.targets.firefox.profileNames = [ config.home.username ];
  };
}
