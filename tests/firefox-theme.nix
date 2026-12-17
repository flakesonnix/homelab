{ pkgs, self }:
let
  home = self.nixosConfigurations.p53.config.home-manager.users.lucy;
  firefox = home.programs.firefox;
  colors = home.lib.stylix.colors.withHashtag;
  profile = firefox.profiles.lucy;
  profilePath = "${firefox.profilesPath}/${profile.path}";
  python = pkgs.python3.withPackages (ps: [
    ps.selenium
    ps.tinycss2
  ]);
  chrome = home.home.file."${profilePath}/chrome/userChrome.css".source;
  userJs = home.home.file."${profilePath}/user.js".source;
  # Retain production policies, but never point a test process at the real HOME.
  browser = firefox.finalPackage.override { appDataDir = null; };
in
assert firefox.configPath == ".mozilla/firefox";
assert profilePath == ".mozilla/firefox/v521bqb2.default-1791635253675";
assert !home.home.file."${firefox.configPath}/profiles.ini".enable;
assert home.home.file."${profilePath}/chrome/userChrome.css".enable;
assert home.home.file."${profilePath}/user.js".enable;
assert profile.settings."toolkit.legacyUserProfileCustomizations.stylesheets";
assert !profile.settings."browser.compactmode.show";
assert profile.settings."browser.uidensity" == 0;
assert !profile.settings."browser.download.autohideButton";
assert !profile.settings."sidebar.verticalTabs";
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
      fontDirectories = [ home.stylix.fonts.sansSerif.package ];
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
