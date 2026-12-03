{ ... }:
let
  certs = import ../../lib/certs.nix;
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
  };

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6697 ];

  # Load the sops-owned key as a private systemd credential for DynamicUser;
  # never copy it to the Nix store or broaden the key's filesystem access.
  systemd.services.soju = {
    after = [ "sops-nix.service" ];
    wants = [ "sops-nix.service" ];
    serviceConfig.LoadCredential = [ "tls-key:${certs.wildcardKeyPath}" ];
  };
  sops.secrets.home-arpa-wildcard-key.restartUnits = [ "soju.service" ];
}
