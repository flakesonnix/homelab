{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  cfg = host.lucy.services.aptCache;
  repo = self.packages.${pkgs.stdenv.hostPlatform.system}.lucy-ca-apt-repo;
  certs = import ../lib/certs.nix;
  vhost = host.services.caddy.virtualHosts."https://apt.home.arpa".extraConfig;
in
assert cfg.enable;
assert cfg.port == 3142;
assert lib.hasInfix "10.8.0.1" cfg.listen;
assert lib.elem cfg.port host.networking.firewall.interfaces.br0.allowedTCPPorts;
assert lib.hasInfix "ForeGround=1" host.systemd.services."apt-cacher-ng".serviceConfig.ExecStart;
assert host.systemd.services."apt-cacher-ng".serviceConfig.User == "aptcacher";
assert lib.hasInfix "CacheDir: ${cfg.dataDir}" (
  builtins.readFile host.environment.etc."apt-cacher-ng/acng.conf".source
);
assert
  !lib.hasInfix "CacheDir: /var/tmp" (
    builtins.readFile host.environment.etc."apt-cacher-ng/acng.conf".source
  );
assert lib.hasInfix "tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}" vhost;
assert lib.elem "root * ${repo}" (lib.splitString "\n" vhost);
assert lib.hasInfix "file_server" vhost;
assert lib.elem "apt.intrnl.home.arpa,apt.home.arpa,apt,10.8.0.1,fd00:cafe:1::1"
  host.services.dnsmasq.settings.host-record;
assert lib.elem "apt.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."10.8.0.1";
assert lib.elem "apt.home.arpa"
  host.microvm.vms.dns.config.config.networking.hosts."fd00:cafe:1::1";
pkgs.runCommand "apt-cache-check" { nativeBuildInputs = [ pkgs.gnugrep ]; } ''
  deb="${repo}/pool/main/l/lucy-ca/lucy-ca_2026.10.18_all.deb"
  test -s "$deb"
  grep -Fq "Filename: pool/main/l/lucy-ca/lucy-ca_2026.10.18_all.deb" \
    "${repo}/dists/stable/main/binary-all/Packages"
  test -s "${repo}/dists/stable/main/binary-all/Packages.gz"
  test -s "${repo}/dists/stable/main/binary-all/Packages.xz"
  grep -Fq "Suite: stable" "${repo}/dists/stable/Release"
  grep -Fq "Components: main" "${repo}/dists/stable/Release"
  grep -Fq "SHA256:" "${repo}/dists/stable/Release"
  touch "$out"
''
