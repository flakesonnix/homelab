{
  lib,
  pkgs,
  wrappers,
  toggles,
  stylixColors,
  frameworkLib,
  osConfig,
  ...
}:
let
  # homeEnv stylixColors carries the same "#rrggbb" values HM exposed as
  # config.lib.stylix.colors.withHashtag; adapt through the same helper
  # the pre-conversion file used (cf. modules/home/waybar.nix).
  theme = frameworkLib.theme.fromStylix { lib.stylix.colors.withHashtag = stylixColors; };
  inherit (theme) colors;
  ca = pkgs.callPackage ../../../pkgs/lucy-ca { };

  # Firefox launched from the existing nix profile still uses the legacy
  # directory. Keep the populated profile rather than creating an empty one.
  configPath = ".mozilla/firefox";
  profileRelPath = "v521bqb2.default-1791635253675";
  profileDir = "${configPath}/${profileRelPath}";

  # --- Package: replicate HM's programs.firefox wrapPackage by hand ---
  # Pre-conversion, HM (mkFirefoxModule.nix, wrapPackage/callWithAppDataDir)
  # applied our package through `package.override` with a function and,
  # because `cfg` is among pkgs.firefox.override's arguments, merged:
  #   cfg = old.cfg or { }
  #   extraPolicies = (old.extraPolicies or { }) // cfg.policies
  #   pkcs11Modules = (old.pkcs11Modules or [ ]) ++ cfg.pkcs11Modules
  # plus appDataDir iff configPath differs from HM's platform default.
  # With home.stateVersion 26.05 the Linux default is
  # ".config/mozilla/firefox", so ".mozilla/firefox" differs and HM passed
  # appDataDir = "/home/lucy/.mozilla/firefox" (homeDirectory + configPath);
  # the wrapper turns that into --set MOZ_APP_DATA. cfg.policies resolved
  # to exactly the Certificates policy below (ExtensionSettings = { } from
  # HM's mkMerge of empty mkIfs does not survive the policies option type,
  # and cfg.pkcs11Modules was [ ]). Passing the identical function through
  # the shim below therefore yields the identical wrapped derivation:
  # wrapFirefox(pkgs.firefox.override <fn>), whose passthru override is
  # wrappers' generic one (re-wraps the inner package, retaining policies
  # when later overridden, e.g. appDataDir = null in the theme test).
  #
  # No flags/env/nativeMessagingHosts to preserve (none existed in this
  # file). The shim mirrors the nixpkgs wrapper's override signature
  # (functor + __functionArgs, as lib.makeOverridable does); calling
  # firefox.override below forwards to pkgs.firefox.override, and the
  # result is re-wrapped, exactly as HM reached it pre-conversion.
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
  policies = {
    # Public trust anchor only; the private CA key stays on mireo.
    # The shared NixOS module (modules/nixos/lucy-ca.nix) also sets the
    # higher-priority system policy.
    Certificates.Install = [ "${ca}/${ca.certificateFile}" ];
  };
  finalFirefoxPackage = firefox.override (old: {
    cfg = old.cfg or { };
    extraPolicies = (old.extraPolicies or { }) // policies;
    pkcs11Modules = old.pkcs11Modules or [ ];
    appDataDir = "/home/lucy/${configPath}";
  });

  # --- Profile settings ---
  # Stylix's HM firefox target (stylix.targets.firefox.profileNames =
  # [ "lucy" ] pre-conversion, firefox.enable = true in
  # modules/home/stylix.nix) merged these prefs into the profile:
  # fonts from stylix.fonts (all Iosevka there; font sizes are Stylix's
  # applications=12 / terminal=applications defaults, scaled x4/3 for
  # pixels) and reader-mode colors from the palette. The NixOS stylix
  # config (osConfig) is their post-conversion home, so read them there
  # with the pre-conversion values as fallbacks (cf. programs/vesktop.nix).
  stylixFonts = osConfig.stylix.fonts or { };
  fontName = kind: (stylixFonts.${kind} or { }).name or "Iosevka";
  fontSizes = stylixFonts.sizes or { };
  applicationsSize = fontSizes.applications or 12;
  terminalSize = fontSizes.terminal or applicationsSize;
  stylixFontSize = size: builtins.floor (size * 4.0 / 3.0 + 0.5);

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
    # Was lib.mkDefault 0 under HM (module-system priority, invisible in
    # the rendered user.js); plain 0 renders identically.
    "browser.startup.page" = 0;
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

    # Stylix HM firefox target (see above): fonts + reader mode.
    "font.name.monospace.x-western" = fontName "monospace";
    "font.name.sans-serif.x-western" = fontName "sansSerif";
    "font.name.serif.x-western" = fontName "serif";
    "font.size.monospace.x-western" = stylixFontSize terminalSize;
    "font.size.variable.x-western" = stylixFontSize applicationsSize;
    "reader.color_scheme" = "custom";
    "reader.custom_colors.background" = colors.base00;
    "reader.custom_colors.foreground" = colors.base05;
    "reader.custom_colors.selection-highlight" = colors.base04;
    "reader.custom_colors.unvisited-links" = colors.base0D;
    "reader.custom_colors.visited-links" = colors.base0E;
  };

  # Verbatim from HM's mkFirefoxModule.nix (mkUserJs/userPrefValue): with
  # preConfig/extraConfig/bookmarks/extensions all empty (this profile),
  # user.js is exactly this rendering of `settings` — mapAttrsToList sorts
  # by name, bools/ints/strings go through builtins.toJSON directly.
  userPrefValue =
    pref:
    builtins.toJSON (
      if lib.isBool pref || lib.isInt pref || lib.isString pref || lib.isPath pref then
        pref
      else
        builtins.toJSON pref
    );
  mkUserJs = prePrefs: prefs: extraPrefs: ''
    // Generated by Home Manager.

    ${prePrefs}

    ${lib.concatStrings (
      lib.mapAttrsToList (name: value: ''
        user_pref("${name}", ${userPrefValue value});
      '') prefs
    )}

    ${extraPrefs}
  '';
  userJs = mkUserJs "" settings "";
in
lib.optionalAttrs (toggles.firefox.enable or false) {
  packages = [ finalFirefoxPackage ];

  # HM installed, under "${profilesPath}/${profile.path}/" (profilesPath =
  # configPath on Linux): user.js (above), chrome/userChrome.css (below,
  # verbatim from the pre-conversion profile userChrome), and an empty
  # .keep. It also generated profiles.ini (Profile0 default +
  # General StartWithLastProfile/Version=2), but this file disabled that
  # entry (home.file."${configPath}/profiles.ini".enable = false) because
  # Firefox owns the registry (retain its StoreID and other local
  # profiles) — so, as pre-conversion, no profiles.ini is emitted here.
  files = {
    "${profileDir}/.keep".text = "";
    "${profileDir}/user.js".text = userJs;
    "${profileDir}/chrome/userChrome.css".text = ''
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

  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };
}
