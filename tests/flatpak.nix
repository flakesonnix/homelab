{ pkgs, self }:
let
  inherit (pkgs) lib;
  p53 = self.nixosConfigurations.p53.config;
  # nix-flatpak is a NixOS module now (was services.flatpak in Home Manager);
  # homeEnv forwards the merged data services.flatpak block to it.
  flatpakCfg = p53.services.flatpak;
  flatpak = p53.services.flatpak.package;
  mireo = self.nixosConfigurations.mireo.config;
in
assert p53.services.flatpak.enable;
assert lib.elem flatpak p53.environment.systemPackages;
assert lib.elem flatpak p53.services.dbus.packages;
assert p53.xdg.portal.enable;
assert flatpakCfg.enable;
assert lib.any (
  remote:
  remote.name == "flathub" && remote.location == "https://dl.flathub.org/repo/flathub.flatpakrepo"
) flatpakCfg.remotes;
# TeamSpeak is native now: Flathub's pinned 6.0.0-beta5.2 tarball vanished
# upstream (404), breaking every activation. The native package overrides
# nixpkgs' same-broken pin to 6.0.0-beta5.3 (data/packages/home.nix).
assert
  !lib.any (
    package:
    (if builtins.isString package then package else package.appId or "") == "com.teamspeak.TeamSpeak"
  ) flatpakCfg.packages;
assert lib.any (
  package: (package.pname or "") == "teamspeak6-client" && (package.version or "") == "6.0.0-beta5.3"
) p53.users.users.lucy.packages;
assert !mireo.services.flatpak.enable;
pkgs.runCommand "p53-flatpak-check" { } ''
  touch "$out"
''
