{ pkgs, self }:
let
  home = self.nixosConfigurations.p53.config.home-manager.users.lucy;
  profile = home.programs.firefox.profiles.lucy;
  python = pkgs.python3.withPackages (ps: [
    ps.selenium
    ps.tinycss2
  ]);
  chrome = pkgs.writeText "firefox-userChrome.css" profile.userChrome;
in
assert profile.settings."toolkit.legacyUserProfileCustomizations.stylesheets";
assert profile.settings."browser.compactmode.show";
assert profile.settings."browser.uidensity" == 1;
assert !profile.settings."sidebar.verticalTabs";
pkgs.runCommand "firefox-theme"
  {
    nativeBuildInputs = [
      python
      pkgs.geckodriver
      home.programs.firefox.finalPackage
    ];
    expectedBackground = home.lib.stylix.colors.withHashtag.base00;
    expectedText = home.lib.stylix.colors.withHashtag.base05;
    expectedFont = home.stylix.fonts.monospace.name;
    FONTCONFIG_FILE = pkgs.makeFontsConf {
      fontDirectories = [ home.stylix.fonts.monospace.package ];
    };
  }
  ''
    export HOME="$TMPDIR/home"
    export MOZ_HEADLESS=1
    export MOZ_DISABLE_CONTENT_SANDBOX=1
    mkdir -p "$HOME"
    python3 ${./firefox-theme.py} ${chrome}
    touch "$out"
  ''
