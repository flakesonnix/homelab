{
  config,
  lib,
  ...
}:
let
  cfg = config.lucy.wildcard;
  certs = import ../../lib/certs.nix;
in
{
  options.lucy.wildcard = {
    enable = lib.mkEnableOption "wildcard TLS certificate for home.arpa and all subdomains";

    keySecretName = lib.mkOption {
      type = lib.types.str;
      default = "home-arpa-wildcard-key";
      description = "sops secret holding the wildcard private key (PEM).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.lucy.secrets.enable;
        message = "lucy.wildcard.enable requires lucy.secrets.enable (sops-nix).";
      }
    ];

    # Public leaf certificate; the key never enters the Nix store.
    environment.etc."ssl/certs/lucy-wildcard.crt".source = ../../pkgs/lucy-ca/wildcard.crt;

    sops.secrets.${cfg.keySecretName} = {
      owner = "caddy";
      group = "caddy";
      mode = "0440";
      path = certs.wildcardKeyPath;
    };

    # Caddy must not start before sops-nix has decrypted the key.
    systemd.services.caddy = {
      after = [ "sops-nix.service" ];
      wants = [ "sops-nix.service" ];
    };
  };
}
