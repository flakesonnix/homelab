{
  pkgs,
  lib,
  self,
}:
let
  ca = pkgs.callPackage ../pkgs/lucy-ca { };
  rootCertificate = "${ca}/${ca.certificateFile}";
  wildcard = ../pkgs/lucy-ca/wildcard.crt;
  certs = import ../lib/certs.nix;
  mireo = self.nixosConfigurations.mireo.config;
  vhosts = mireo.services.caddy.virtualHosts;
  fxsync = vhosts."https://fxsync.home.arpa".extraConfig;
  catchAll = vhosts."https://*.home.arpa".extraConfig;
  secret = mireo.sops.secrets."home-arpa-wildcard-key";
  tlsLine = "tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}";
in
assert mireo.lucy.wildcard.enable;
assert mireo.lucy.secrets.enable;
assert toString mireo.environment.etc."ssl/certs/lucy-wildcard.crt".source == toString wildcard;
assert secret.path == certs.wildcardKeyPath;
assert secret.owner == "caddy" && secret.group == "caddy" && secret.mode == "0440";
assert lib.elem "sops-nix.service" mireo.systemd.services.caddy.after;
assert lib.elem tlsLine (lib.splitString "\n" fxsync);
assert !lib.elem "tls internal" (lib.splitString "\n" fxsync);
assert lib.elem tlsLine (lib.splitString "\n" catchAll);
pkgs.runCommand "lucy-wildcard-check" { nativeBuildInputs = [ pkgs.openssl ]; } ''
  openssl verify -CAfile ${rootCertificate} ${wildcard}
  openssl x509 -in ${wildcard} -noout -ext subjectAltName | grep -q 'DNS:home.arpa'
  openssl x509 -in ${wildcard} -noout -ext subjectAltName | grep -q 'DNS:\*.home.arpa'
  openssl x509 -in ${wildcard} -noout -ext basicConstraints | grep -q 'CA:FALSE'
  ! grep -q 'PRIVATE KEY' ${wildcard}
  test "$(openssl x509 -in ${wildcard} -outform DER | sha256sum | cut -d' ' -f1)" = "acc06d20f2add9b59c4e2a21ece59d1e854aa4fd90ead66ee184ae362e5376a0"
  echo 'PASS: home.arpa wildcard cert, sops key and Caddy vhosts'
  touch $out
''
