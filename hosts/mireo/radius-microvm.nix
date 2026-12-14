# FreeRADIUS microVM for the Aruba AP 515 (10.8.0.141).
# EAP-TTLS/PAP against the LLDAP VM: users authenticate with their directory
# password; only members of cn=users,ou=groups are accepted.
{ inputs, ... }:
let
  vmIps = import ./vm-ips.nix;
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "radius";
      ip = vmIps.radius;
      mem = 256; # measured ~95M used of 384 (2026-12-14)
      vcpu = 1;
      udpPorts = [
        1812
        1813
      ];
      config = {
        sops.defaultSopsFile = ../../hosts/mireo/secrets.yaml;
        sops.age.keyFile = "/etc/sops/age/keys.txt";
        sops.secrets."radius/local-secret" = { };
        sops.secrets."radius/ap515-secret" = { };
        sops.secrets."lldap/admin-password" = { };
        imports = [
          inputs.sops-nix.nixosModules.sops
          ../../modules/nixos/radius-ldap.nix
        ];
        lucy.services.radiusLdap.enable = true;
      };
    })
  ];
}
