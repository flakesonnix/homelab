{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.radius.config.config;
  service = guest.systemd.services.freeradius.serviceConfig;
  configText = service.ExecStartPre;
  clients = guest.sops.templates."radius/clients.conf".content;
  ap = "aruba-ap515";
in
# The Aruba AP is the only RADIUS client; its secret comes from SOPS.
assert lib.hasInfix "ipaddr = 10.8.0.141" clients;
assert lib.hasInfix "client ${ap}" clients;
assert lib.hasInfix "radius/ap515-secret" (toString guest.sops.secrets."radius/ap515-secret".key);
assert builtins.elem 1812 guest.networking.firewall.allowedUDPPorts;
assert builtins.elem 1813 guest.networking.firewall.allowedUDPPorts;
assert guest.services.freeradius.enable;
assert guest.lucy.services.radiusLdap.enable;
assert lib.hasInfix "default_eap_type = ttls" configText;
assert lib.hasInfix "Auth-Type LDAP" configText;
assert lib.hasInfix "memberOf=cn=users,ou=groups" (
  builtins.readFile ../modules/nixos/radius-ldap.nix
);
assert lib.hasInfix "nix2twink.gay" configText;
assert !lib.hasInfix "radius.nix2twink.gay" configText;
assert lib.hasInfix "checkhost nix2twink.gay" configText;
assert lib.hasInfix "LoadCredential" (builtins.readFile ../modules/nixos/radius-ldap.nix);
# Public Let's Encrypt certificate, synced from gelbetasse for both services.
assert lib.hasInfix "gelbetasse.org" (toString guest.systemd.services.radius-certificates.script);
assert guest.systemd.timers.radius-certificates.wantedBy == [ "timers.target" ];
assert lib.hasInfix "radius-certificates.service" (
  toString guest.systemd.services.freeradius.wants
);
pkgs.testers.runNixOSTest {
  name = "radius-ldap";
  nodes.machine = { pkgs, ... }: {
    virtualisation.memorySize = 2048;
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "10.8.0.12";
        prefixLength = 24;
      }
    ];
    services.openldap = {
      enable = true;
      urlList = [ "ldap://10.8.0.12:3890/" ];
      settings.children = {
        "cn=schema".includes = [
          "${pkgs.openldap}/etc/schema/core.ldif"
          "${pkgs.openldap}/etc/schema/cosine.ldif"
          "${pkgs.openldap}/etc/schema/inetorgperson.ldif"
        ];
        "olcDatabase={1}mdb".attrs = {
          objectClass = [
            "olcDatabaseConfig"
            "olcMdbConfig"
          ];
          olcDatabase = "{1}mdb";
          olcDbDirectory = "/var/lib/openldap/db";
          olcSuffix = "dc=home,dc=arpa";
          olcRootDN = "uid=admin,ou=people,dc=home,dc=arpa";
          olcRootPW = "fixture-bind-password";
          olcAccess = [
            "{0}to attrs=userPassword by self write by anonymous auth by * none"
            "{1}to * by * read"
          ];
        };
      };
      declarativeContents."dc=home,dc=arpa" = ''
        dn: dc=home,dc=arpa
        objectClass: domain
        dc: home

        dn: ou=people,dc=home,dc=arpa
        objectClass: organizationalUnit
        ou: people

        dn: ou=groups,dc=home,dc=arpa
        objectClass: organizationalUnit
        ou: groups

        dn: uid=lucy,ou=people,dc=home,dc=arpa
        objectClass: inetOrgPerson
        uid: lucy
        cn: Lucy
        sn: Fixture
        mail: lucy@home.arpa
        userPassword: fixture-user-password

        dn: cn=users,ou=groups,dc=home,dc=arpa
        objectClass: groupOfNames
        cn: users
        member: uid=lucy,ou=people,dc=home,dc=arpa
      '';
    };
    environment.systemPackages = [ pkgs.freeradius ];
  };

  testScript = ''
    machine.wait_for_unit("openldap.service")
    machine.succeed("ldapsearch -x -H ldap://10.8.0.12:3890 -b 'uid=lucy,ou=people,dc=home,dc=arpa' -D 'uid=lucy,ou=people,dc=home,dc=arpa' -w fixture-user-password uid")
    machine.fail("ldapsearch -x -H ldap://10.8.0.12:3890 -b 'uid=lucy,ou=people,dc=home,dc=arpa' -D 'uid=lucy,ou=people,dc=home,dc=arpa' -w wrong uid")
  '';
}
