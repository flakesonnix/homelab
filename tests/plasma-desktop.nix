{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  homeCfg = cfg.home-manager.users.lucy;
  hostPkgs = self.nixosConfigurations.p53.pkgs;
  plasma = homeCfg.programs.plasma;

  sessions = lib.sort builtins.lessThan (
    lib.concatMap (p: p.providedSessions) cfg.services.displayManager.sessionPackages
  );

  # systemPackages contains buildEnv-style entries without a `pname`.
  hasPackage = package: lib.any (p: p.drvPath == package.drvPath) cfg.environment.systemPackages;
  kdeApp = name: hasPackage hostPkgs.kdePackages.${name};

  # plasma-manager evaluates every key to an attrset wrapping `value`.
  kv =
    file: group: key:
    plasma.configFile.${file}.${group}.${key}.value;

  inherit (plasma) panels;
  top = lib.findFirst (p: p.location == "top") (throw "top panel missing") panels;
  bottom = lib.findFirst (p: p.location == "bottom") (throw "bottom panel missing") panels;
  widgetNames = panel: map (w: w.name) panel.widgets;
  hasWidget = panel: name: lib.elem name (widgetNames panel);

  iconTasks = lib.findFirst (
    w: w.name == "org.kde.plasma.icontasks"
  ) (throw "icontasks missing") bottom.widgets;

  darkScheme = homeCfg.xdg.dataFile."color-schemes/MacOSDark.colors".source;
  lightScheme = homeCfg.xdg.dataFile."color-schemes/MacOSLight.colors".source;
  schemeText = builtins.readFile;

  # The managed keys rendered the way plasma-manager writes them
  # (group -> key -> value), so the build step can grep the real values.
  flatten =
    file: lib.mapAttrs (_: group: lib.mapAttrs (_: key: key.value) group) plasma.configFile.${file};
  kwinrc = pkgs.writeText "kwinrc" (lib.generators.toINI { } (flatten "kwinrc"));
  breezerc = pkgs.writeText "breezerc" (lib.generators.toINI { } (flatten "breezerc"));
in
assert lib.assertMsg
  (
    cfg.lucy.plasma.enable
    && cfg.lucy.plasma.macos.enable
    && cfg.lucy.plasma.macos.defaultSession
    && cfg.lucy.plasma.macos.theme == "dark"
    && cfg.services.displayManager.defaultSession == "plasma"
    &&
      sessions == [
        "dwl-scroll"
        "plasma"
      ]
    && cfg.lucy.plasma.displayManager == "sddm"
    && cfg.services.displayManager.sddm.enable
    && cfg.services.displayManager.sddm.wayland.enable
    && cfg.security.pam.services.sddm.fprintAuth
    && !cfg.services.displayManager.gdm.enable
    && !cfg.services.greetd.enable
    && cfg.environment.sessionVariables.QT_QUICK_CONTROLS_STYLE == "org.kde.breeze"
    && cfg.services.desktopManager.plasma6.enable
  )
  "p53: Plasma is the default SDDM session (macOS profile), dwl-scroll stays installed and selectable, SDDM + fingerprint stay, QQC2 style is org.kde.breeze";
assert lib.assertMsg (
  lib.all kdeApp [
    "dolphin"
    "konsole"
    "kate"
    "spectacle"
    "systemsettings"
    "plasma-systemmonitor"
    "krunner"
  ]
  && hasPackage hostPkgs.whitesur-icon-theme
  # Inter ships through the fonts flag, not as a system package.
  && lib.any (p: p.drvPath == hostPkgs.inter.drvPath) cfg.fonts.packages
  && cfg.programs.kdeconnect.enable
) "p53: KDE apps, WhiteSur icons and Inter are installed for the macOS profile";
assert lib.assertMsg (
  plasma.enable
  && plasma.overrideConfig
  && !homeCfg.stylix.targets.kde.enable
  && !homeCfg.stylix.targets.qt.enable
) "plasma-manager is on with overrideConfig, and stylix's kde/qt targets are off";
assert lib.assertMsg
  (
    builtins.length panels == 2
    &&
      map (p: p.location) panels == [
        "top"
        "bottom"
      ]
    && lib.all (p: p.floating) panels
    && bottom.alignment == "center"
    && bottom.lengthMode == "fit"
    && hasWidget bottom "org.kde.plasma.icontasks"
    && builtins.length bottom.widgets == 3 # icontasks + separator + trash
    && hasWidget top "org.kde.plasma.appmenu"
    && hasWidget top "org.kde.plasma.systemtray"
    && hasWidget top "org.kde.plasma.digitalclock"
    && hasWidget top "org.kde.plasma.kickoff"
    && top.lengthMode == "fill"
  )
  "plasma-desktop: floating top menu bar and centred floating bottom dock with the expected widgets";
assert lib.assertMsg (lib.all (l: lib.elem l iconTasks.config.General.launchers) [
  "applications:org.kde.dolphin.desktop"
  "applications:org.kde.konsole.desktop"
  "applications:org.kde.kate.desktop"
  "applications:systemsettings.desktop"
]) "plasma-desktop: the dock launches the pinned KDE apps";
assert lib.assertMsg
  (
    lib.hasInfix "X" (kv "kwinrc" "org.kde.kdecoration2" "ButtonsOnLeft")
    && lib.hasInfix "I" (kv "kwinrc" "org.kde.kdecoration2" "ButtonsOnLeft")
    && lib.hasInfix "A" (kv "kwinrc" "org.kde.kdecoration2" "ButtonsOnLeft")
    && kv "kwinrc" "org.kde.kdecoration2" "ButtonsOnRight" == ""
    && kv "kwinrc" "org.kde.kdecoration2" "ButtonsOnLeft" == "XIA"
    && kv "kwinrc" "Plugins" "blurEnabled"
    && kv "breezerc" "Common" "ShadowSize" == "ShadowLarge"
  )
  "plasma-desktop: KWin keeps close/minimise/maximise on the left, blur on and large Breeze shadows";
assert lib.assertMsg
  (
    kv "kdeglobals" "General" "ColorScheme" == "MacOSDark"
    && kv "kdeglobals" "UiSettings" "ColorScheme" == "MacOSDark"
    && kv "kdeglobals" "Icons" "Theme" == "WhiteSur-dark"
    && kv "kdeglobals" "KDE" "widgetStyle" == "Breeze"
    && kv "kdeglobals" "KDE" "LookAndFeelPackage" == "org.kde.breezedark.desktop"
    && plasma.fonts.general.family == "Inter"
    && plasma.fonts.fixedWidth.family == "Iosevka"
  )
  "plasma-desktop: the dark colour scheme, WhiteSur-dark icons, Breeze style and Inter/Iosevka fonts are selected";
assert lib.assertMsg (
  lib.hasInfix "[General]" (schemeText darkScheme)
  && lib.hasInfix "[Colors:Selection]" (schemeText darkScheme)
  && lib.hasInfix "[General]" (schemeText lightScheme)
  && lib.hasInfix "[Colors:Selection]" (schemeText lightScheme)
) "plasma-desktop: both colour scheme files are installed with a General and a Selection group";
assert lib.assertMsg (
  !(self.nixosConfigurations.mireo.config.lucy.plasma.macos.enable or false)
) "mireo must not carry the macOS Plasma profile";
pkgs.runCommand "plasma-desktop" { } ''
  dark=${darkScheme}
  light=${lightScheme}
  echo "colour schemes: $dark $light"
  for scheme in "$dark" "$light"; do
    grep -q '^\[General\]$' "$scheme"
    grep -q '^\[Colors:Selection\]$' "$scheme"
    grep -q '^ColorScheme=MacOS\(Dark\|Light\)$' "$scheme"
    grep -q '^Name=macOS \(Dark\|Light\)$' "$scheme"
  done
  grep -q '^ColorScheme=MacOSDark$' "$dark"
  grep -q '^Name=macOS Dark$' "$dark"
  grep -q '^ColorScheme=MacOSLight$' "$light"
  grep -q '^Name=macOS Light$' "$light"

  grep -q '^ButtonsOnLeft=XIA$' ${kwinrc}
  grep -q '^ButtonsOnRight=$' ${kwinrc}
  grep -q '^blurEnabled=true$' ${kwinrc}
  grep -q '^\[Common\]$' ${breezerc}
  grep -q '^ShadowSize=ShadowLarge$' ${breezerc}
  touch "$out"
''
