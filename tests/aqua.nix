{
  pkgs,
  self,
}:
let
  inherit (pkgs) lib;
  eval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      modules = [ { system.stateVersion = "26.05"; } ] ++ modules;
    }).config;
  disabled = eval [ ../modules/nixos/aqua.nix ];
  custom = eval [
    ../modules/nixos/aqua.nix
    {
      lucy.aqua.enable = true;
      lucy.aqua.settings = {
        workspaces = [
          "main"
          "chat"
          "web"
        ];
        dock.extraPins = [
          {
            name = "Notes";
            icon = "accessories-text-editor";
            command = [
              "foot"
              "notes"
            ];
          }
        ];
        idle = {
          lockAfter = 200;
          powerOffAfter = 400;
        };
      };
    }
  ];
  # p53 imports profiles/aqua.nix, so Aqua ships enabled there; the other hosts
  # and a disabled p53 stay untouched.
  p53 = self.nixosConfigurations.p53.config;
  mireo = self.nixosConfigurations.mireo.config;
  withoutAqua =
    (self.nixosConfigurations.p53.extendModules {
      modules = [ { lucy.aqua.enable = lib.mkForce false; } ];
    }).config;
  provides = name: package: lib.elem name (package.providedSessions or [ ]);
  session =
    lib.findFirst (provides "aqua") (throw "aqua session missing")
      custom.services.displayManager.sessionPackages;
  p53Session =
    lib.findFirst (provides "aqua") (throw "aqua session missing on p53")
      p53.services.displayManager.sessionPackages;
  desktop = custom.lucy.aqua.desktopPackage;
  autohideDock = import ../pkgs/aqua {
    inherit pkgs;
    settings.dock.hideDelay = 700;
  };
  # A configured wallpaper replaces the generated gradient by file content.
  walled = eval [
    ../modules/nixos/aqua.nix
    {
      lucy.aqua.enable = true;
      lucy.aqua.settings.wallpaper = ../home/lucy/wallpapers/p53.jpg;
    }
  ];
  aquaServices = lib.filterAttrs (name: _: lib.hasPrefix "aqua-" name) custom.systemd.user.services;
  rejectsSettings =
    settings:
    !(builtins.tryEval (
      builtins.deepSeq
        (eval [
          ../modules/nixos/aqua.nix
          { lucy.aqua.settings = settings; }
        ]).lucy.aqua.settings
        true
    )).success;
  # Cross-field validation happens in the session renderer.
  rejectsRender =
    settings:
    !(builtins.tryEval (
      (import ../pkgs/aqua {
        inherit pkgs;
        inherit settings;
      }).drvPath
    )).success;
in
assert !disabled.lucy.aqua.enable;
assert disabled.services.displayManager.sessionPackages == [ ];
assert lib.all (name: !(disabled.systemd.user.services ? ${name})) (lib.attrNames aquaServices);
assert !mireo.lucy.aqua.enable;
assert !lib.any (provides "aqua") mireo.services.displayManager.sessionPackages;
assert !lib.any (provides "aqua") withoutAqua.services.displayManager.sessionPackages;
assert !withoutAqua.lucy.aqua.enable;
assert lib.all (
  p: provides "aqua" p || lib.elem p withoutAqua.services.displayManager.sessionPackages
) p53.services.displayManager.sessionPackages;
assert lib.any (provides "aqua") p53.services.displayManager.sessionPackages;
assert p53.services.displayManager.gdm.enable;
assert p53.services.displayManager.defaultSession == null;
assert p53.services.displayManager.gdm.enable == withoutAqua.services.displayManager.gdm.enable;
assert
  p53.services.displayManager.defaultSession == withoutAqua.services.displayManager.defaultSession;
assert p53.lucy.dwlScroll.settings == withoutAqua.lucy.dwlScroll.settings;
assert p53.lucy.dwlScroll.package.drvPath == withoutAqua.lucy.dwlScroll.package.drvPath;
assert p53.programs.sway.package.drvPath == withoutAqua.programs.sway.package.drvPath;
assert p53.programs.ewm.package.drvPath == withoutAqua.programs.ewm.package.drvPath;
assert lib.elem session custom.environment.systemPackages;
assert custom.security.pam.services ? swaylock;
assert custom.services.gvfs.enable && custom.services.tumbler.enable;
assert custom.xdg.portal.enable;
assert custom.xdg.portal.wlr.enable;
assert custom.xdg.portal.config.aqua.default == "gtk";
assert custom.xdg.portal.config.aqua."org.freedesktop.impl.portal.ScreenCast" == "wlr";
assert !custom.systemd.user.services ? dwl-scroll-tray;
assert !mireo.systemd.user.services ? aqua-bar;
assert lib.all
  (
    name:
    let
      unit = custom.systemd.user.services.${name};
    in
    unit.wantedBy == [ "aqua-session.target" ]
    && unit.requisite == [ "aqua-session.target" ]
    && unit.partOf == [ "aqua-session.target" ]
    && lib.elem "aqua-session.target" unit.after
    &&
      unit.unitConfig.ConditionEnvironment == [
        "XDG_CURRENT_DESKTOP=aqua"
        "WAYLAND_DISPLAY"
      ]
  )
  [
    "aqua-bar"
    "aqua-windows"
    "aqua-dock"
    "aqua-background"
    "aqua-polkit"
    "aqua-notifications"
    "aqua-clipboard"
    "aqua-idle"
  ];
assert lib.elem "aqua-notifications.service" custom.systemd.user.services.aqua-bar.after;
assert custom.systemd.user.services.aqua-lock.wantedBy == [ ];
assert custom.systemd.user.services.aqua-lock.serviceConfig.Type == "notify";
assert custom.systemd.user.services.aqua-windows.serviceConfig.Type == "notify";
assert custom.systemd.user.services.aqua-dock.serviceConfig.Type == "notify";
assert custom.systemd.user.services.aqua-dock.serviceConfig.RuntimeDirectoryMode == "0700";
assert lib.elem "aqua-windows.service" custom.systemd.user.services.aqua-dock.after;
assert lib.all (unit: unit.environment.AQUA_CONFIG_DIR == "${desktop}/share/aqua") (
  lib.attrValues aquaServices
);
assert custom.systemd.user.services.aqua-windows.serviceConfig.RuntimeDirectoryMode == "0700";
assert custom.systemd.user.services.aqua-windows.serviceConfig.RuntimeDirectory == "aqua-windows";
assert lib.elem "aqua-windows.service" custom.systemd.user.services.aqua-bar.after;
assert lib.getName desktop.dock == "aqua-dock";
assert
  custom.systemd.user.services.aqua-notifications.serviceConfig.BusName == "org.erikreider.swaync.cc";
assert custom.systemd.user.services.aqua-clipboard.serviceConfig.ExecStart != "";
assert
  custom.lucy.aqua.settings.workspaces == [
    "main"
    "chat"
    "web"
  ];
assert custom.lucy.aqua.settings.dock.hideDelay == 0;
assert rejectsSettings {
  dock.iconSize = 20;
};
assert rejectsSettings { workspaces = [ ]; };
assert rejectsSettings {
  workspaces = [
    "a"
    "a"
  ];
};
assert rejectsSettings {
  unknownSetting = true;
};
assert rejectsRender {
  idle = {
    lockAfter = 500;
    powerOffAfter = 400;
  };
};
assert rejectsSettings {
  dock.extraPins = [
    {
      name = "x";
      icon = "y";
    }
  ];
};
pkgs.runCommand "aqua-module-check"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.libxml2
      pkgs.python3
    ];
  }
  ''
    trap 'echo "Aqua check failed at line $LINENO" >&2' ERR
    share=${desktop}/share/aqua

    # Session entry: lowercase desktop id, wrapper and startup scripts are valid bash.
    grep -q '^DesktopNames=aqua$' ${p53Session}/share/wayland-sessions/aqua.desktop
    grep -q '^Name=Aqua$' ${p53Session}/share/wayland-sessions/aqua.desktop
    wrapper=$(sed -n 's/^Exec=//p' ${session}/share/wayland-sessions/aqua.desktop)
    test -x "$wrapper"
    ${pkgs.bash}/bin/bash -n "$wrapper"
    grep -q 'XDG_CURRENT_DESKTOP=aqua' "$wrapper"
    grep -q 'unset-environment' "$wrapper"
    grep -q 'LABWC_UPDATE_ACTIVATION_ENV=0' "$wrapper"
    grep -q 'QT_QPA_PLATFORMTHEME=qgnomeplatform' "$wrapper"
    grep -q 'DCONF_PROFILE="$AQUA_CONFIG_DIR/dconf-profile"' "$wrapper"
    grep -q 'FONTCONFIG_FILE="$AQUA_CONFIG_DIR/fonts.conf"' "$wrapper"
    grep -q 'AQUA_SESSION_PATH="$PATH"' "$wrapper"
    grep -qF -- '-C "$labwc_dir"' "$wrapper"
    startup=$(sed -n 's/.* -s \(.*\) &/\1/p' "$wrapper")
    test -n "$startup"
    ${pkgs.bash}/bin/bash -n "$startup"
    grep -q 'aqua-session.target' "$startup"
    test -x ${pkgs.dbus}/bin/dbus-update-activation-environment

    # Session assets: theme discovered via XDG_DATA_DIRS, not a config override.
    test ! -e $share/labwc/themerc-override
    # Wallpaper: a configured image is installed under its content, and the
    # background service points at the extensionless asset.
    walledShare=${walled.lucy.aqua.desktopPackage}/share/aqua
    test "$(head -c 3 $walledShare/wallpaper | od -An -tx1 | tr -d ' \n')" = ffd8ff
    test ! -e $walledShare/wallpaper.svg
    grep -qF '"$AQUA_CONFIG_DIR/wallpaper"' ${walled.systemd.user.services.aqua-background.serviceConfig.ExecStart}
    grep -q '<svg' ${desktop}/share/aqua/wallpaper
    test -f ${desktop}/share/themes/Aqua/labwc/themerc
    grep -q 'border.width: 1' ${desktop}/share/themes/Aqua/labwc/themerc
    for icon in ${desktop}/share/themes/Aqua/labwc/*.svg; do
      xmllint --noout "$icon"
    done
    test -f ${desktop}/share/themes/Aqua/labwc/close-active.svg
    grep -q '#ff5f57' ${desktop}/share/themes/Aqua/labwc/close-active.svg

    # Compositor config: named workspaces, valid action vocabulary.
    xmllint --noout $share/labwc/rc.xml $share/labwc/menu.xml
    python3 ${./aqua-keybinds.py} ${p53.lucy.aqua.desktopPackage}/share/aqua/labwc/rc.xml
    grep -q 'to="main"' $share/labwc/rc.xml
    grep -q '<name>chat</name>' $share/labwc/rc.xml
    grep -q 'number="3"' $share/labwc/rc.xml
    grep -q 'cornerRadius>12<' $share/labwc/rc.xml
    grep -q 'ToggleMaximize' $share/labwc/rc.xml
    grep -q 'ToggleShowDesktop' $share/labwc/rc.xml
    grep -q '<name>Aqua</name>' $share/labwc/rc.xml
    grep -q 'windowRule type="dialog"' $share/labwc/rc.xml

    # Control tool: launcher fallback and lock wiring.
    test -x ${desktop}/bin/aqua-control
    ${pkgs.bash}/bin/bash -n ${desktop}/bin/aqua-control
    grep -q 'command -v firefox' ${desktop}/bin/aqua-control
    ${lib.concatMapStringsSep "\n" (name: ''
      ${pkgs.bash}/bin/bash -n ${custom.systemd.user.services.${name}.serviceConfig.ExecStart}
      grep -qF '${desktop}/share/aqua/session-path.sh' ${
        custom.systemd.user.services.${name}.serviceConfig.ExecStart
      }
    '') (lib.attrNames aquaServices)}

    # The actual shared prelude restores user-installed executables, without
    # copying arbitrary environment variables or dropping systemd's base PATH.
    ${pkgs.bash}/bin/bash -n $share/session-path.sh
    mkdir -p "$TMPDIR/user-bin" "$TMPDIR/base-bin"
    printf '#!${pkgs.runtimeShell}\nexit 0\n' > "$TMPDIR/user-bin/aqua-path-fixture"
    chmod +x "$TMPDIR/user-bin/aqua-path-fixture"
    export AQUA_SESSION_PATH="$TMPDIR/user-bin"
    PATH="$TMPDIR/base-bin" ${pkgs.bash}/bin/bash -c '. "$1"; command -v aqua-path-fixture; test "$PATH" = "$AQUA_SESSION_PATH:$2"' aqua-path-test "$share/session-path.sh" "$TMPDIR/base-bin"
    mkdir -p "$TMPDIR/fake-home/.nix-profile/bin"
    cp "$TMPDIR/user-bin/aqua-path-fixture" "$TMPDIR/fake-home/.nix-profile/bin/"
    HOME="$TMPDIR/fake-home" USER=aqua-test AQUA_SESSION_PATH="" PATH="${pkgs.coreutils}/bin" \
      ${pkgs.bash}/bin/bash -c '. "$1"; test "$(command -v aqua-path-fixture)" = "$HOME/.nix-profile/bin/aqua-path-fixture"' aqua-path-fallback "$share/session-path.sh"

    # The writer and picker share an isolated DB, even with conflicting user config.
    export XDG_RUNTIME_DIR="$TMPDIR/runtime"
    mkdir -m 700 -p "$XDG_RUNTIME_DIR/aqua"
    export CLIPHIST_DB_PATH="$TMPDIR/wrong.db"
    export CLIPHIST_CONFIG_PATH="$TMPDIR/wrong.conf"
    printf 'db-path %s\n' "$TMPDIR/wrong.db" > "$CLIPHIST_CONFIG_PATH"
    printf 'aqua clipboard test' | ${lib.getExe desktop.clipboard} store
    ${lib.getExe desktop.clipboard} list | ${lib.getExe desktop.clipboard} decode > decoded
    test "$(cat decoded)" = 'aqua clipboard test'
    test -f "$XDG_RUNTIME_DIR/aqua/clipboard.db"
    test ! -e "$TMPDIR/wrong.db"

    # Dconf profile: aqua DB precedes the user's existing profile.
    grep -q '^user-db:aqua$' $share/dconf-profile
    grep -q '^file-db:' $share/dconf-profile
    grep -q '^user-db:user$' $share/dconf-profile
    ! grep -q 'cursor-theme' $share/dconf-profile
    export DCONF_PROFILE="$share/dconf-profile" XDG_CONFIG_HOME="$TMPDIR/config"
    test "$(${pkgs.dconf}/bin/dconf read /org/gnome/desktop/interface/gtk-theme)" = "'WhiteSur-Dark'"
    test "$(${pkgs.dconf}/bin/dconf read /org/gnome/desktop/wm/preferences/button-layout)" = "'close,minimize,maximize:'"

    # Waybar config.
    test "$(jq -r '.name' $share/waybar.json)" = aqua
    jq -e '.layer == "top" and .position == "top"' $share/waybar.json >/dev/null
    jq -e '.["modules-left"] == ["custom/aqua", "custom/active-app", "custom/app-menu"]' $share/waybar.json >/dev/null
    jq -e '.["custom/active-app"].escape == true and .["custom/active-app"]."max-length" == 32 and (.["custom/active-app"] | has("interval") | not) and .["custom/active-app"]."restart-interval" == 1' $share/waybar.json >/dev/null
    jq -e '.["modules-center"] == [] and .["modules-right"][-1] == "clock"' $share/waybar.json >/dev/null
    grep -q '{timeTo}' $share/waybar.json
    grep -q 'swaync-client' $share/waybar.json

    # Notification center config and styles.
    test "$(jq -r '.positionX' $share/notifications.json)" = right
    jq -e '."widget-config".dnd.text == "Do not disturb"' $share/notifications.json >/dev/null
    grep -q '.control-center' $share/notifications.css
    grep -q '.notification-content' $share/notifications.css
    grep -q '.widget-title' $share/notifications.css

    # Native dock keeps the public settings and literal argv, not shell text.
    test -x ${desktop}/bin/aqua-dock
    test ! -e $share/dock.config
    jq -e '.hideDelay == 0 and .iconSize == 40 and (.pins | length) == 5' $share/dock.json >/dev/null
    jq -e '.hideDelay == 700' ${autohideDock.files."dock.json"} >/dev/null
    jq -e '.pins[-1].command == ["foot", "notes"] and .pins[-1].name == "Notes"' $share/dock.json >/dev/null
    jq -e '.pins[2].appIds | index("org.mozilla.firefox") != null' $share/dock.json >/dev/null
    grep -q 'window#aqua-dock' $share/dock.css
    grep -q '.running-dot' $share/dock.css
    grep -q 'aqua-dock-menu' $share/dock.css
    grep -qF '${lib.getExe desktop.dock}' ${custom.systemd.user.services.aqua-dock.serviceConfig.ExecStart}
    test -f $share/switcher.css

    # Terminal + idle configs.
    grep -q 'Iosevka' $share/alacritty.toml
    grep -q 'timeout 200' $share/idle.conf
    grep -q 'timeout 400' $share/idle.conf

    # Labwc uses the theme from the desktop package through XDG_DATA_DIRS.
    grep -qF -- "${desktop}/share" "$wrapper"
    touch "$out"
  ''
