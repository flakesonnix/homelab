{
  config,
  lib,
  pkgs,
  frameworkLib,
  ...
}:
let
  theme = frameworkLib.theme.fromStylix config;
  inherit (theme) colors gradient;
  ca = pkgs.callPackage ../../../pkgs/lucy-ca { };
  # Keep upstream CSS and its GPL-3.0 license together; import without IFD.
  wmfox = pkgs.fetchFromGitHub {
    owner = "cankurttekin";
    repo = "wmfox";
    rev = "3053a57842714a22074d47795779d95cbd167367";
    hash = "sha256-lAJZIKCjwd8BVRTf0Xd8VV1acTT6Sl8AFVZokxxIU5k=";
  };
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
          "browser.compactmode.show" = true;
          "browser.newtabpage.enabled" = false;
          "browser.startup.homepage" = "about:blank";
          "browser.tabs.inTitlebar" = 1;
          "browser.toolbars.bookmarks.visibility" = "never";
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "browser.uidensity" = 1;
          "sidebar.revamp" = false;
          "sidebar.verticalTabs" = false;
          "browser.download.useDownloadDir" = false;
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
          /* wmfox layout, with Kuromi Cyberdeck colors supplied by Stylix.
             https://github.com/cankurttekin/wmfox */
          @import url("file://${wmfox}/userChrome.css");

          :root {
            --tab-font: "${config.stylix.fonts.monospace.name}", monospace;
            --urlbar-font: "${config.stylix.fonts.monospace.name}", monospace;
            --tab-min-height: 28px !important;
            --urlbar-height-setting: 32px;
            --tab-active-bg-color: ${colors.base02};
            --tab-inactive-bg-color: ${colors.base01};
            --tab-active-fg-fallback-color: ${colors.base05};
            --tab-inactive-fg-fallback-color: ${colors.base05};
            --tab-hover-bg-color: ${colors.base02};
            --urlbar-focused-bg-color: ${colors.base01};
            --urlbar-not-focused-bg-color: ${colors.base00};
            --sidebar-bg-color: ${colors.base00};
            --sidebar-content-bg: ${colors.base01};
            --tab-number-bg: ${colors.base00};
            --tab-number-fg: ${colors.base0D};
            --urlbar-text-color: ${colors.base05};
            --toolbar-text-color: ${colors.base05};
            --panel-text-color: ${colors.base05};
            --urlbar-row-hover-bg: ${colors.base02};
            --urlbar-row-hover-fg: ${colors.base05};
            --menuitem-hover-bg: ${colors.base02};
            --menuitem-hover-fg: ${colors.base05};

            --toolbar-bgcolor: ${colors.base00} !important;
            --toolbar-color: ${colors.base05} !important;
            --tab-selected-bgcolor: ${colors.base02} !important;
            --tab-selected-textcolor: ${colors.base05} !important;
            --toolbarbutton-icon-fill: ${colors.base05} !important;
            --lwt-accent-color: ${colors.base00} !important;
            --focus-outline-color: ${colors.base0C} !important;
            --toolbar-field-focus-border-color: ${colors.base0E} !important;
            --arrowpanel-border-color: ${colors.base0E}66 !important;
            --arrowpanel-border-radius: 8px !important;
            --arrowpanel-menuitem-border-radius: 4px !important;
            --toolbarbutton-border-radius: 4px !important;
            --urlbar-border-radius: 6px !important;
          }

          #navigator-toolbox {
            font-family: var(--tab-font) !important;
          }

          #TabsToolbar {
            padding: 0 !important;
            background: ${colors.base00} !important;
            border-top: 1px solid ${colors.base0E}66 !important;
            box-sizing: border-box !important;
          }

          #TabsToolbar,
          .tabbrowser-tab {
            font-size: 13px !important;
          }

          .tab-background {
            border-radius: 0 !important;
          }

          .tabbrowser-tab .tab-content {
            padding-inline-end: 8px !important;
          }

          #tabbrowser-tabs .tabbrowser-tab[selected] .tab-content {
            box-shadow: inset 0 2px ${colors.base0E} !important;
          }

          .tabbrowser-tab .tab-content::before {
            display: flex;
            align-items: center;
            align-self: stretch;
            padding: 0 0.5em !important;
            font-variant-numeric: tabular-nums;
          }

          .tabbrowser-tab[selected] .tab-content::before {
            color: ${colors.base00} !important;
            background: ${
              gradient "90deg" [
                colors.base0E
                colors.base0D
                colors.base0C
              ]
            } !important;
          }

          #nav-bar {
            border: 1px solid ${colors.base0E}66 !important;
            border-bottom: none !important;
            border-radius: 8px 8px 0 0 !important;
            box-shadow: 0 -4px 18px ${colors.base00}99 !important;
          }

          #urlbar-container {
            font-size: 14px !important;
          }

          #urlbar-background,
          .searchbar-textbox {
            border-radius: 6px !important;
          }

          #urlbar[focused] > #urlbar-background {
            border: 1px solid ${colors.base0E} !important;
            box-shadow: 0 0 12px ${colors.base0E}33 !important;
          }

          /* The fixed bottom toolbar needs its suggestions above the field. */
          #urlbar .urlbarView {
            border: 1px solid ${colors.base0E}66 !important;
            border-radius: 8px 8px 0 0 !important;
            box-shadow: 0 -6px 24px ${colors.base00}99 !important;
          }

          /* Minimal, but keep security, containers, zoom and link previews. */
          #tracking-protection-icon-container,
          #urlbar-zoom-button,
          #userContext-label,
          #userContext-indicator {
            display: revert !important;
          }

          #statuspanel {
            display: revert !important;
            bottom: var(--tab-min-height) !important;
          }

          #statuspanel-label {
            background: ${colors.base01} !important;
            color: ${colors.base05} !important;
            border-color: ${colors.base0E}66 !important;
            font-family: var(--tab-font) !important;
          }

          /* Never show a private-window marker in a normal window. */
          .private-browsing-indicator-with-label,
          #private-browsing-indicator-with-label {
            display: none !important;
          }

          :root[privatebrowsingmode] .private-browsing-indicator-with-label,
          :root[privatebrowsingmode] #private-browsing-indicator-with-label {
            display: flex !important;
          }

          #firefox-view-button {
            display: none !important;
          }

          /* Fixed chrome must not cover fullscreen video or leave a gap. */
          :root[inDOMFullscreen] #navigator-toolbox {
            visibility: collapse !important;
          }

          :root[inFullscreen]:not([inDOMFullscreen]) #navigator-toolbox:not(:hover):not(:focus-within) {
            transform: translateY(var(--tab-min-height)) !important;
          }

          :root:is([inFullscreen], [inDOMFullscreen], [chromehidden~="toolbar"]) #browser {
            margin-bottom: 0 !important;
          }
        '';
      };
    };

    # Firefox owns the registry: retain its StoreID and the other local profiles.
    home.file."${config.programs.firefox.configPath}/profiles.ini".enable = false;

    stylix.targets.firefox.profileNames = [ config.home.username ];
  };
}
