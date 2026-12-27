{ pkgs }:
# NOTE: plain firefox/discord/ollama-cuda entries were removed
# 2026-12-27 — firefox and vesktop (Discord client) come from the
# home layer, ollama from the per-host services.ollama services;
# the duplicates only shadowed/collided in the profiles.
let
  devTools = with pkgs; [
    gcc
    gdb
    cmake
    ninja
    autoconf
    automake
    libtool
    pkg-config
    ccache
    gnumake
    tree
    dust
  ];
in
{

  clion = {
    description = "CLion IDE";
    targets = [ "user" ];
    packages.user = [ pkgs.jetbrains.clion ];
    tags = [
      "dev"
      "jetbrains"
    ];
  };

  swaybg = {
    description = "swaybg wallpaper";
    targets = [ "system" ];
    packages.system = [ pkgs.swaybg ];
    tags = [
      "desktop"
      "wayland"
    ];
  };

  devBase = {
    description = "Dev tools (gcc, gdb, cmake, ninja, etc.)";
    targets = [ "user" ];
    packages.user = devTools;
    tags = [ "dev" ];
  };

  pwvucontrol = {
    description = "PipeWire volume control";
    targets = [ "user" ];
    packages.user = [ pkgs.pwvucontrol ];
    tags = [
      "desktop"
      "audio"
    ];
  };

  scrcpy = {
    description = "scrcpy Android screen mirror";
    targets = [ "user" ];
    packages.user = [ pkgs.scrcpy ];
    tags = [
      "desktop"
      "android"
    ];
  };

  nload = {
    description = "nload network monitor";
    targets = [ "user" ];
    packages.user = [ pkgs.nload ];
    tags = [
      "cli"
      "network"
    ];
  };

  iotop = {
    description = "iotop I/O monitor";
    targets = [ "user" ];
    packages.user = [ pkgs.iotop ];
    tags = [
      "cli"
      "monitoring"
    ];
  };

  iftop = {
    description = "iftop network monitor";
    targets = [ "user" ];
    packages.user = [ pkgs.iftop ];
    tags = [
      "cli"
      "monitoring"
    ];
  };
}
