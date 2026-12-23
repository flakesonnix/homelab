{
  pkgs,
  self,
  lib ? pkgs.lib,
}:
let
  # homeEnv (modules/nixos/home-env.nix) is the aggregated replacement
  # for the HM lucy user: packages/files below are its option surface
  # (files entries are normalized { source, mode, permissions?, text? }).
  nixosConfig = self.nixosConfigurations.p53.config;
  homeEnv = nixosConfig.homeEnv.lucy;
  # Stylix palette with "#rrggbb" (same source homeEnv core uses).
  colors = nixosConfig.lib.stylix.colors.withHashtag;
  configPath = ".mozilla/firefox";
  profilePath = "${configPath}/v521bqb2.default-1791635253675";
  entryText = e: e.text or (builtins.readFile e.source);
  chromeFile = homeEnv.files."${profilePath}/chrome/userChrome.css";
  userJsFile = homeEnv.files."${profilePath}/user.js";
  chrome = chromeFile.source;
  userJs = userJsFile.source;
  userJsText = entryText userJsFile;
  firefoxWrapped = lib.findFirst (p: (p.pname or "") == "firefox") null homeEnv.packages;
  python = pkgs.python3.withPackages (ps: [
    ps.selenium
    ps.tinycss2
  ]);
  # Retain production policies (the wrapped package's passthru override
  # re-wraps the inner firefox with the new args merged), but never point
  # a test process at the real HOME.
  browser = firefoxWrapped.override { appDataDir = null; };
in
assert firefoxWrapped != null;
assert homeEnv.files ? "${profilePath}/chrome/userChrome.css";
assert homeEnv.files ? "${profilePath}/user.js";
assert !(homeEnv.files ? "${configPath}/profiles.ini");
assert chromeFile.mode == "link";
assert userJsFile.mode == "link";
assert lib.hasInfix ''user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);''
  userJsText;
assert lib.hasInfix ''user_pref("browser.compactmode.show", false);'' userJsText;
assert lib.hasInfix ''user_pref("browser.uidensity", 0);'' userJsText;
assert lib.hasInfix ''user_pref("browser.download.autohideButton", false);'' userJsText;
assert lib.hasInfix ''user_pref("sidebar.verticalTabs", false);'' userJsText;
pkgs.runCommand "firefox-theme"
  {
    nativeBuildInputs = [
      python
      pkgs.geckodriver
      browser
    ];
    expectedBackground = colors.base00;
    expectedToolbar = "color-mix(in srgb, ${colors.base00} 88%, ${colors.base01})";
    expectedSelected = "color-mix(in srgb, ${colors.base00} 64%, ${colors.base01})";
    expectedText = colors.base05;
    FONTCONFIG_FILE = pkgs.makeFontsConf {
      # Pre-conversion this was HM stylix's sansSerif package (Iosevka,
      # modules/home/stylix.nix); the package itself is unchanged.
      fontDirectories = [ pkgs.iosevka ];
    };
  }
  ''
    export HOME="$TMPDIR/home"
    export MOZ_HEADLESS=1
    export MOZ_DISABLE_CONTENT_SANDBOX=1
    mkdir -p "$HOME"
    python3 ${./firefox-theme.py} ${chrome} ${userJs}
    touch "$out"
  ''
