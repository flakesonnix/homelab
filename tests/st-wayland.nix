{
  pkgs,
  meowscroll,
  terminal ? pkgs.callPackage (meowscroll.outPath + "/pkgs/st-wayland") { },
}:
let
  inherit (pkgs) lib;
  dwlDir = meowscroll.outPath + "/pkgs/dwl-scroll";
  compositor = pkgs.callPackage dwlDir {
    inherit terminal;
    enableXWayland = false;
    settings = import (dwlDir + "/keybinds.nix") {
      inherit pkgs;
      terminal = null;
    };
  };
  observer = pkgs.writeShellScript "st-wayland-observer" ''
    exec ${lib.getExe pkgs.python3} ${./st-wayland.py} --observe
  '';
in
pkgs.runCommand "st-wayland-headless"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.ncurses
      pkgs.wtype
      pkgs.wlr-randr
      pkgs.grim
      pkgs.wl-clipboard
      (pkgs.python3.withPackages (ps: [ ps.pillow ]))
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.iosevka ]; };
    TERMINFO = "${terminal.terminfo}/share/terminfo";
    ST_TEST_COLORS = builtins.toJSON terminal.appearance.colors;
  }
  ''
    # The binary must link Wayland directly, with no X11 client dependency.
    readelf -d ${lib.getExe terminal} > dependencies
    grep -Fq 'libwayland-client.so' dependencies
    if grep -E 'lib(X11|Xft|Xrender|xcb)\.' dependencies; then
      echo 'st unexpectedly links an X11 client library' >&2
      exit 1
    fi
    infocmp st-256color > /dev/null
    python3 ${./st-wayland.py} ${lib.getExe compositor} ${observer}
    touch "$out"
  ''
