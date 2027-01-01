{ pkgs, meowscroll }:
let
  inherit (pkgs) lib;
  dwlDir = meowscroll.outPath + "/pkgs/dwl-scroll";
  settings = (import (dwlDir + "/config.nix") { inherit lib; }).defaults;
  visualizer = import (dwlDir + "/visualizer.nix") { inherit pkgs settings; };
  compositor = pkgs.callPackage dwlDir { };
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
    ${lib.getExe' visualizer.kwybars "kwybarsctl"} validate-config --config ${visualizer.configFile}
    # Bypass the PATH wrapper only here, to supply fake audio capture processes.
    python3 ${dwlDir + "/visualizer_recovery_test.py"} \
      ${visualizer.kwybars}/bin/.kwybars-daemon-wrapped \
      ${visualizer.configFile}
    python3 ${dwlDir + "/visualizer_test.py"} \
      ${lib.getExe compositor} \
      ${lib.getExe' visualizer.kwybars "kwybars-overlay"} \
      ${visualizer.configFile}
    touch "$out"
  ''
