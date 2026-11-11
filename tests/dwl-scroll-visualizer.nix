{ pkgs }:
let
  inherit (pkgs) lib;
  settings = (import ../pkgs/dwl-scroll/config.nix { inherit lib; }).defaults;
  visualizer = import ../pkgs/dwl-scroll/visualizer.nix { inherit pkgs settings; };
  compositor = pkgs.callPackage ../pkgs/dwl-scroll { };
in
pkgs.runCommand "dwl-scroll-visualizer-check"
  {
    nativeBuildInputs = with pkgs; [
      dbus
      foot
      grim
      swaybg
      wtype
      (python3.withPackages (ps: [ ps.pillow ]))
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.iosevka ]; };
  }
  ''
    export HOME="$TMPDIR"
    ${pkgs.bash}/bin/bash -n ${lib.getExe visualizer}
    ${lib.getExe' pkgs.kwybars "kwybarsctl"} validate-config --config ${visualizer.configFile}
    python3 ${../pkgs/dwl-scroll/visualizer_test.py} \
      ${lib.getExe compositor} \
      ${lib.getExe' pkgs.kwybars "kwybars-overlay"} \
      ${visualizer.configFile}
    touch "$out"
  ''
