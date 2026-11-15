{ pkgs }:
let
  desktop = import ../pkgs/aqua {
    inherit pkgs;
    settings.dock.hideDelay = 0;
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
      wlr-randr
      grim
      dbus
      libnotify
      wl-clipboard
      (python3.withPackages (ps: [ ps.pillow ]))
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf {
      fontDirectories = [
        pkgs.inter
        pkgs.iosevka
        pkgs.nerd-fonts.symbols-only
      ];
    };
    AQUA_TEST_DATA_DIRS = "${desktop}/share:${pkgs.whitesur-gtk-theme}/share:${pkgs.whitesur-icon-theme}/share:${pkgs.hicolor-icon-theme}/share";
  }
  ''
    dbus-run-session --config-file=${busConfig} -- python3 ${./aqua-smoke.py} ${desktop}
  ''
