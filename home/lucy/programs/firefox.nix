{
  config,
  lib,
  pkgs,
  frameworkLib,
  ...
}:
let
  theme = frameworkLib.theme.fromStylix config;
  inherit (theme) colors;
  ca = pkgs.callPackage ../../../pkgs/lucy-ca { };
in
{
  config = lib.mkIf config.programs.firefox.enable {
    programs.firefox = {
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
          /* Native Firefox layout and controls; only adapt the color palette.
             Keep spacing, fonts, button visibility and fullscreen behavior upstream. */
          :root {
            color-scheme: dark !important;
            --toolbox-background-color: ${colors.base00} !important;
            --toolbox-background-color-inactive: ${colors.base00} !important;
            --toolbox-text-color: ${colors.base05} !important;
            --toolbox-text-color-inactive: ${colors.base05} !important;
            --toolbar-color-scheme: dark !important;
            --toolbar-background-color: ${colors.base00} !important;
            --toolbar-text-color: ${colors.base05} !important;
            --toolbar-field-background-color: ${colors.base00} !important;
            --toolbar-field-background-color-focus: ${colors.base00} !important;
            --toolbar-field-text-color: ${colors.base05} !important;
            --toolbar-field-text-color-focus: ${colors.base05} !important;
            --toolbar-field-border-color: ${colors.base01} !important;
            --toolbar-field-border-color-focus: ${colors.base0D} !important;
            --tab-background-color-selected: ${colors.base01} !important;
            --tab-text-color: ${colors.base05} !important;
            --tab-text-color-hover: ${colors.base05} !important;
            --tab-text-color-selected: ${colors.base05} !important;
            --toolbarbutton-icon-fill: ${colors.base05} !important;
            --panel-background-color: ${colors.base00} !important;
            --panel-text-color: ${colors.base05} !important;
            --panel-border-color: ${colors.base01} !important;
            --panel-separator-color: ${colors.base01} !important;
            --focus-outline-color: ${colors.base0D} !important;
          }
        '';
      };
    };

    # Firefox owns the registry: retain its StoreID and the other local profiles.
    home.file."${config.programs.firefox.configPath}/profiles.ini".enable = false;

    stylix.targets.firefox.profileNames = [ config.home.username ];
  };
}
