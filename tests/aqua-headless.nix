{ pkgs }:
let
  desktop = import ../pkgs/aqua {
    inherit pkgs;
    settings.dock = {
      hideDelay = 0;
      extraPins = [
        {
          name = "Extra pin";
          icon = "aqua-fixture";
          command = [
            "foot"
            "--app-id=foot"
            "--title=Literal $not_a_command; \"quoted\""
            "sleep"
            "60"
          ];
        }
      ];
    };
  };
  pointer = pkgs.stdenv.mkDerivation {
    pname = "aqua-test-pointer";
    version = "1";
    dontUnpack = true;
    nativeBuildInputs = [
      pkgs.pkg-config
      pkgs.wayland-scanner
    ];
    buildInputs = [ pkgs.wayland ];
    buildPhase = ''
      protocol=${pkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml
      wayland-scanner client-header "$protocol" virtual-pointer.h
      wayland-scanner private-code "$protocol" virtual-pointer.c
      $CC -std=c11 -Wall -Wextra -Werror -Wno-unused-parameter -I. \
        ${./aqua-pointer.c} virtual-pointer.c $(pkg-config --cflags --libs wayland-client) -o aqua-test-pointer
    '';
    installPhase = ''
      install -Dm755 aqua-test-pointer "$out/bin/aqua-test-pointer"
    '';
  };
  busConfig = pkgs.writeText "aqua-test-bus.conf" ''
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
pkgs.runCommand "aqua-headless-check"
  {
    nativeBuildInputs = with pkgs; [
      labwc
      desktop.dock
      waybar
      swaynotificationcenter
      swaybg
      fuzzel
      foot
      wtype
      pointer
      wlr-randr
      grim
      dbus
      libnotify
      wl-clipboard
      fontconfig
      (python3.withPackages (ps: [ ps.pillow ]))
    ];
    AQUA_TEST_DATA_DIRS = "${desktop}/share:${pkgs.whitesur-gtk-theme}/share:${pkgs.whitesur-icon-theme}/share:${pkgs.adwaita-icon-theme}/share:${pkgs.hicolor-icon-theme}/share";
    AQUA_TEST_MINIMAL_PATH = pkgs.lib.makeBinPath [ pkgs.coreutils ];
  }
  ''
    dbus-run-session --config-file=${busConfig} -- python3 ${./aqua-smoke.py} ${desktop}
  ''
