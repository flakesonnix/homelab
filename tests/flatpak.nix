{ pkgs, self }:
let
  inherit (pkgs) lib;
  p53 = self.nixosConfigurations.p53.config;
  home = p53.home-manager.users.lucy.services.flatpak;
  flatpak = p53.services.flatpak.package;
  mireo = self.nixosConfigurations.mireo.config;
in
assert p53.services.flatpak.enable;
assert lib.elem flatpak p53.environment.systemPackages;
assert lib.elem flatpak p53.services.dbus.packages;
assert p53.xdg.portal.enable;
assert home.enable;
assert lib.any (
  remote:
  remote.name == "flathub" && remote.location == "https://dl.flathub.org/repo/flathub.flatpakrepo"
) home.remotes;
assert lib.any (package: package.appId == "com.teamspeak.TeamSpeak") home.packages;
assert !mireo.services.flatpak.enable;
pkgs.runCommand "p53-flatpak-check" { } ''
  touch "$out"
''
