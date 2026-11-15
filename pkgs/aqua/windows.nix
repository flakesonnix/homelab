{ pkgs }:
pkgs.stdenv.mkDerivation {
  pname = "aqua-windows";
  version = "1";
  dontUnpack = true;
  nativeBuildInputs = [
    pkgs.pkg-config
    pkgs.wayland-scanner
  ];
  buildInputs = [
    pkgs.wayland
    pkgs.gtk3
    pkgs.gtk-layer-shell
    pkgs.systemd
    pkgs.libxkbcommon
  ];
  buildPhase = ''
    protocol=${pkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-foreign-toplevel-management-unstable-v1.xml
    wayland-scanner client-header "$protocol" toplevel.h
    wayland-scanner private-code "$protocol" toplevel.c
    $CC -std=c11 -Wall -Wextra -Werror -Wno-unused-parameter -I. \
      ${./windows.c} toplevel.c $(pkg-config --cflags --libs wayland-client gtk+-3.0 gtk-layer-shell-0 gio-unix-2.0 libsystemd xkbcommon) -o aqua-windows
  '';
  installPhase = ''
    install -Dm755 aqua-windows "$out/bin/aqua-windows"
  '';
  meta.mainProgram = "aqua-windows";
}
