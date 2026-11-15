{ pkgs }:
pkgs.stdenv.mkDerivation {
  pname = "aqua-windows";
  version = "1";
  dontUnpack = true;
  nativeBuildInputs = [
    pkgs.pkg-config
    pkgs.wayland-scanner
  ];
  buildInputs = [ pkgs.wayland ];
  buildPhase = ''
    protocol=${pkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-foreign-toplevel-management-unstable-v1.xml
    wayland-scanner client-header "$protocol" toplevel.h
    wayland-scanner private-code "$protocol" toplevel.c
    $CC -std=c11 -Wall -Wextra -Werror -Wno-unused-parameter -I. \
      ${./windows.c} toplevel.c $(pkg-config --cflags --libs wayland-client) -o aqua-windows
  '';
  installPhase = ''
    install -Dm755 aqua-windows "$out/bin/aqua-windows"
  '';
  meta.mainProgram = "aqua-windows";
}
