{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  homeCfg = cfg.homeEnv.lucy;
  # Normalized homeEnv file entry -> its text (inline text or store source).
  entryText = e: e.text or (builtins.readFile e.source);
  # GTK font settings emitted by the gnome-theme homeEnv subsystem.
  gtkSettings = lib.concatStringsSep "\n" (
    map (p: entryText homeCfg.files.${p}) (
      lib.filter (p: homeCfg.files ? ${p}) [
        ".config/gtk-3.0/settings.ini"
        ".config/gtk-4.0/settings.ini"
      ]
    )
  );
  # Firefox profile user.js emitted by the firefox homeEnv subsystem (A5).
  userJsTexts = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (_: entryText) (lib.filterAttrs (n: _: lib.hasSuffix "/user.js" n) homeCfg.files)
  );
  # Wrapped Firefox package in the home profile, if the firefox subsystem
  # ships one (its distribution policies.json may not exist when policies
  # are delivered as files instead; the /etc policy check below covers it).
  firefoxPkg = lib.findFirst (p: (p.pname or "") == "firefox") null homeCfg.packages;
  ca = pkgs.callPackage ../pkgs/lucy-ca { };
  caCertificate = "${ca}/${ca.certificateFile}";
  # The editor homeEnv subsystem ships neovim's finalPackage (with
  # extraPackages on its PATH) rather than sqlfluff as a top-level package;
  # fall back to upstream pkgs.sqlfluff, which is what gets embedded.
  sqlfluff = lib.findFirst (
    p: (p.pname or "") == "sqlfluff"
  ) self.nixosConfigurations.p53.pkgs.sqlfluff homeCfg.packages;
  sessions = lib.sort builtins.lessThan (
    lib.concatMap (p: p.providedSessions) cfg.services.displayManager.sessionPackages
  );
  # dwl owns the dual-GPU selection that SwayFX used to set up. Keep the
  # same scenario coverage against the session-local command block.
  drmScript = pkgs.writeText "desktop-drm.sh" (
    lib.replaceStrings [ "/dev/dri/by-path/" ] [ "\"$TMPDIR\"/drm/by-path/" ]
      cfg.lucy.dwlScroll.extraSessionCommands
  );
in
assert lib.assertMsg (
  lib.all (family: builtins.head cfg.fonts.fontconfig.defaultFonts.${family} == "Iosevka") [
    "serif"
    "sansSerif"
    "monospace"
  ]
  && lib.elem "Symbols Nerd Font Mono" cfg.fonts.fontconfig.defaultFonts.monospace
  && lib.elem "Noto Color Emoji" cfg.fonts.fontconfig.defaultFonts.emoji
  && lib.any (p: p.drvPath == pkgs.iosevka.drvPath) cfg.fonts.packages
  && lib.all (family: cfg.stylix.fonts.${family}.name == "Iosevka") [
    "serif"
    "sansSerif"
    "monospace"
  ]
  && lib.hasInfix "gtk-font-name=Iosevka" gtkSettings
  && homeCfg.alacrittySettings.font.normal.family == "Iosevka"
  && homeCfg.alacrittySettings.font.bold.family == "Iosevka"
  && homeCfg.dconfSettings."org/gnome/desktop/interface".font-name == "Iosevka 11"
  && homeCfg.dconfSettings."org/gnome/desktop/interface".monospace-font-name == "Iosevka 11"
) "Iosevka must be the desktop/app default, with icon and emoji fallbacks retained";
assert lib.assertMsg (
  cfg.services.throttled.enable
  && cfg.services.upower.enable
  && lib.elem cfg.services.upower.package cfg.services.dbus.packages
  && lib.elem "upower.service" cfg.systemd.services.throttled.requires
  && lib.elem "upower.service" cfg.systemd.services.throttled.after
) "p53 throttled must have an activatable UPower D-Bus service and start after it";
assert lib.assertMsg
  (
    lib.hasInfix "identity.sync.tokenserver.uri" userJsTexts
    && lib.hasInfix "https://fxsync.home.arpa/1.0/sync/1.5" userJsTexts
    && cfg.programs.firefox.policies.Certificates.Install == [ caCertificate ]
    && !(cfg.programs.firefox.policies.DisableFirefoxAccounts or false)
    && !(cfg.programs.firefox.policies.Certificates.ImportEnterpriseRoots or false)
    &&
      cfg.programs.firefox.policies.Preferences."identity.sync.tokenserver.uri" == {
        Value = "https://fxsync.home.arpa/1.0/sync/1.5";
        Status = "locked";
      }
  )
  "Firefox must use mireo Sync over HTTPS and import the packaged public CA without disabling Mozilla accounts";
assert cfg.hardware.printers.ensureDefaultPrinter == "Lexmark-MX410";
assert lib.any (
  printer:
  printer.name == "Lexmark-MX410"
  && printer.deviceUri == "ipp://cups.home.arpa:631/printers/Lexmark-MX410"
  && printer.model == "drv:///sample.drv/generic.ppd"
) cfg.hardware.printers.ensurePrinters;
assert lib.all (
  printer: !(lib.hasPrefix "smb" printer.deviceUri)
) cfg.hardware.printers.ensurePrinters;
assert !(cfg.sops.secrets ? "samba/lexmark-password");
assert lib.elem "https://attic.home.arpa/homelab" cfg.nix.settings.substituters;
assert lib.elem "homelab:/F+n2movAHVBQ2i7Xe97/IUZxCPeHqd5Ai0ca+EhUBY="
  cfg.nix.settings.trusted-public-keys;
assert lib.assertMsg
  (
    cfg.lucy.dwlScroll.enable
    && cfg.lucy.plasma.enable
    && cfg.lucy.plasma.displayManager == "sddm"
    && cfg.services.displayManager.sddm.enable
    && cfg.security.pam.services.sddm.fprintAuth
    && !cfg.services.displayManager.gdm.enable
    && !cfg.services.greetd.enable
    && !cfg.services.desktopManager.gnome.enable
    && cfg.services.desktopManager.plasma6.enable
    && !cfg.programs.sway.enable
    && !cfg.programs.dwl.enable
    && cfg.lucy.plasma.macos.enable
    && cfg.lucy.plasma.macos.defaultSession
    && cfg.services.displayManager.defaultSession == "plasma"
    && cfg.environment.sessionVariables.QT_QUICK_CONTROLS_STYLE == "org.kde.breeze"
    &&
      sessions == [
        "dwl-scroll"
        "plasma"
      ]
    && !(cfg.environment.sessionVariables ? WLR_DRM_DEVICES)
    && !(homeCfg.sessionVariables ? WLR_DRM_DEVICES)
    && !self.nixosConfigurations.mireo.config.services.desktopManager.gnome.enable
  )
  "p53 must default to the macOS-profiled Plasma session, keep dwl-scroll installed and selectable in SDDM and use org.kde.breeze for Plasma's QML";
assert lib.assertMsg (
  sqlfluff.drvPath == self.nixosConfigurations.p53.pkgs.sqlfluff.drvPath
) "Neovim must use upstream sqlfluff, without the obsolete diff-cover HTML fixture patch";
assert lib.assertMsg (
  cfg.programs.obs-studio.enable
  && cfg.programs.obs-studio.enableVirtualCamera
  && lib.elem "v4l2loopback" cfg.boot.kernelModules
  && lib.any (
    p: p.drvPath == cfg.boot.kernelPackages.v4l2loopback.drvPath
  ) cfg.boot.extraModulePackages
) "OBS virtual camera must retain its kernel module";
assert lib.assertMsg (
  cfg.lucy.gaming.xone.enable
  && lib.any (p: p.drvPath == cfg.boot.kernelPackages.xone.drvPath) cfg.boot.extraModulePackages
  && lib.elem "mt76x2u" cfg.boot.blacklistedKernelModules
  && lib.elem "xpad" cfg.boot.blacklistedKernelModules
) "Xbox wireless dongle (045e:02fe) must use xone_dongle, not mt76x2u (reset loop)";
pkgs.runCommand "desktop-regressions"
  {
    nativeBuildInputs = [
      pkgs.shellcheck
      sqlfluff
    ];
  }
  ''
    ${lib.optionalString (firefoxPkg != null) ''
      if [ -f ${firefoxPkg}/lib/firefox/distribution/policies.json ]; then
        ${pkgs.jq}/bin/jq --exit-status \
          --arg ca "${caCertificate}" \
          '(.policies.Certificates.Install == [$ca]) and (.policies.DisableFirefoxAccounts != true) and (.policies.Certificates.ImportEnterpriseRoots != true)' \
          ${firefoxPkg}/lib/firefox/distribution/policies.json >/dev/null
      fi
    ''}
    ${pkgs.jq}/bin/jq --exit-status \
      --arg ca "${caCertificate}" \
      '(.policies.Certificates.Install == [$ca]) and (.policies.DisableFirefoxAccounts != true) and (.policies.Certificates.ImportEnterpriseRoots != true)' \
      ${cfg.environment.etc."firefox/policies/policies.json".source} >/dev/null

    printf 'SELECT 1;\n' > sqlfluff-smoke.sql
    sqlfluff lint --ignore-local-config --dialect ansi sqlfluff-smoke.sql
    printf 'SELECT  1;\n' | sqlfluff format --ignore-local-config --dialect ansi - > sqlfluff-formatted.sql
    cmp sqlfluff-smoke.sql sqlfluff-formatted.sql

    test ! -e ${cfg.boot.kernelPackages.v4l2loopback}/lib/modules/${cfg.boot.kernelPackages.kernel.modDirVersion}/modules.dep
    ${pkgs.kmod}/bin/modinfo -b ${cfg.system.modulesTree} \
      -k ${cfg.boot.kernelPackages.kernel.modDirVersion} v4l2loopback >/dev/null
    ${pkgs.kmod}/bin/modinfo -b ${cfg.system.modulesTree} \
      -k ${cfg.boot.kernelPackages.kernel.modDirVersion} xone_dongle >/dev/null
    ls ${cfg.hardware.firmware}/lib/firmware/xone_dongle_02fe.bin*

    ${pkgs.shellcheck}/bin/shellcheck --shell=bash ${drmScript}

    mkdir -p "$TMPDIR/drm/by-path"
    touch "$TMPDIR/drm/intel" "$TMPDIR/drm/nvidia"
    for scenario in both intel nvidia neither; do
      (
        intel="$TMPDIR/drm/by-path/pci-0000:00:02.0-card"
        nvidia="$TMPDIR/drm/by-path/pci-0000:01:00.0-card"
        rm -f "$intel" "$nvidia"
        case "$scenario" in
          both|intel) ln -s ../intel "$intel" ;;
        esac
        case "$scenario" in
          both|nvidia) ln -s ../nvidia "$nvidia" ;;
        esac
        export WLR_DRM_DEVICES=stale
        source ${drmScript}
        case "$scenario" in
          both) test "$WLR_DRM_DEVICES" = "$TMPDIR/drm/intel:$TMPDIR/drm/nvidia" ;;
          intel) test "$WLR_DRM_DEVICES" = "$TMPDIR/drm/intel" ;;
          nvidia) test "$WLR_DRM_DEVICES" = "$TMPDIR/drm/nvidia" ;;
          neither) test -z "''${WLR_DRM_DEVICES+x}" ;;
        esac
        test "$NIXOS_OZONE_WL" = 1
      )
    done
    touch "$out"
  ''
