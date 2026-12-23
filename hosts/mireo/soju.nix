{ pkgs, ... }:
let
  certs = import ../../lib/certs.nix;
  python = pkgs.python3;
in
{
  # LAN via the trusted bridge; remote access only through Tailscale.
  services.soju = {
    enable = true;
    hostName = "mireo.home.arpa";
    listen = [ ":6697" ];
    tlsCertificate = certs.wildcardCertPath;
    tlsCertificateKey = "/run/credentials/soju.service/tls-key";
    # Preserve full IRCv3 history, including tags, across restarts.
    messageStoreDriver = "db";
    # Local per-user password files are the only password authority
    # (protocol logins cannot do OIDC); users are created on first login.
    extraConfig = ''
      auth http http://127.0.0.1:18390/
      enable-user-on-auth true
    '';
  };

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6697 ];

  # Load the sops-owned key as a private systemd credential for DynamicUser;
  # never copy it to the Nix store or broaden the key's filesystem access.
  systemd.services.soju = {
    after = [
      "sops-nix.service"
      "soju-local-auth.service"
    ];
    wants = [ "sops-nix.service" ];
    requires = [ "soju-local-auth.service" ];
    serviceConfig.LoadCredential = [ "tls-key:${certs.wildcardKeyPath}" ];
  };
  systemd.services.soju-local-auth = {
    description = "Local password-file authentication for the soju IRC bouncer";
    environment.SOJU_PASSWORD_DIR = "/run/credentials/soju-local-auth.service";
    serviceConfig = {
      DynamicUser = true;
      # Staged per-user passwords (declared host-wide as sso/users/*);
      # credential names are the usernames, so the script can look up
      # $SOJU_PASSWORD_DIR/<username>. Content never enters the store.
      LoadCredential = [
        "lucy:/run/secrets/sso/users/lucy"
        "test:/run/secrets/sso/users/test"
      ];
      ExecStart = "${python}/bin/python ${./soju-local-auth.py}";
      Restart = "always";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
    };
  };
  sops.secrets.home-arpa-wildcard-key.restartUnits = [ "soju.service" ];
}
