{ pkgs }:
let
  python = pkgs.python3.withPackages (ps: [ ps.pygobject3 ]);
  testBus = pkgs.writeText "dwl-rpc-tray-test-bus.conf" ''
    <busconfig>
      <type>session</type>
      <listen>unix:tmpdir=/tmp</listen>
      <auth>EXTERNAL</auth>
      <policy context="default">
        <allow own="*"/>
        <allow send_destination="*"/>
        <allow receive_sender="*"/>
      </policy>
    </busconfig>
  '';
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "dwl-scroll-rpc-tray";
  version = "1";
  dontUnpack = true;
  nativeBuildInputs = [
    pkgs.gobject-introspection
    pkgs.wrapGAppsHook3
  ];
  buildInputs = [
    pkgs.gtk3
    pkgs.libayatana-appindicator
  ];
  installPhase = ''
    runHook preInstall
    install -Dm755 ${./rpc-tray.py} "$out/bin/dwl-scroll-rpc-tray"
    substituteInPlace "$out/bin/dwl-scroll-rpc-tray" \
      --replace-fail '#!/usr/bin/env python3' '#!${python}/bin/python3'
    runHook postInstall
  '';
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    ${python}/bin/python3 ${./rpc-tray-tests.py} ${./rpc-tray.py}
    runHook postCheck
  '';
  doInstallCheck = true;
  nativeInstallCheckInputs = [
    pkgs.dbus
    pkgs.xvfb-run
  ];
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_RUNTIME_DIR="$TMPDIR/runtime"
    export GDK_BACKEND=x11
    unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY
    mkdir -p "$HOME" "$XDG_CONFIG_HOME"
    mkdir -m700 "$XDG_RUNTIME_DIR"
    makeWrapper ${python}/bin/python3 "$TMPDIR/rpc-tray-ui-test" \
      "''${gappsWrapperArgs[@]}" \
      --add-flags ${./rpc-tray-ui-test.py} \
      --add-flags "$out/bin/dwl-scroll-rpc-tray"
    dbus-run-session --config-file=${testBus} -- \
      xvfb-run -a "$TMPDIR/rpc-tray-ui-test"
    runHook postInstallCheck
  '';
  meta = {
    description = "System tray toggle for dwl-scroll Discord Rich Presence";
    mainProgram = "dwl-scroll-rpc-tray";
    platforms = pkgs.lib.platforms.linux;
  };
}
