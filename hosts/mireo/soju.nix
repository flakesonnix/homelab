{ pkgs, ... }:
let
  certs = import ../../lib/certs.nix;
  python = pkgs.python3.withPackages (p: [ p.ldap3 ]);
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
    # LDAP is the only password authority; users are created on first login.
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
      "soju-ldap-auth.service"
    ];
    wants = [ "sops-nix.service" ];
    requires = [ "soju-ldap-auth.service" ];
    serviceConfig.LoadCredential = [ "tls-key:${certs.wildcardKeyPath}" ];
  };
  systemd.services.soju-ldap-auth = {
    description = "LDAP authentication for the soju IRC bouncer";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment.LDAP_HOST = "10.8.0.12";
    environment.LDAP_PORT = "3890";
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${python}/bin/python ${./soju-ldap-auth.py}";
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
