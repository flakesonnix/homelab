# Runtime paths of the home.arpa wildcard TLS certificate.
# The public certificate is installed via environment.etc, the private key is
# decrypted by sops-nix at activation (see modules/nixos/lucy-wildcard.nix).
{
  wildcardCertPath = "/etc/ssl/certs/lucy-wildcard.crt";
  wildcardKeyPath = "/run/secrets/lucy-wildcard.key";
}
