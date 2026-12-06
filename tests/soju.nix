{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  cert = pkgs.runCommand "soju-test-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir -p "$out"
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 \
      -subj '/CN=mireo.home.arpa' -addext 'subjectAltName=DNS:mireo.home.arpa' \
      -keyout "$out/key.pem" -out "$out/cert.pem" 2>/dev/null
  '';
  login = pkgs.writeText "soju-login.py" ''
    import socket, ssl, sys
    username, password, expected = sys.argv[1:]
    ctx = ssl.create_default_context(cafile="${cert}/cert.pem")
    with ctx.wrap_socket(socket.create_connection(('127.0.0.1', 6697)), server_hostname='mireo.home.arpa') as client:
        client.settimeout(10)
        client.sendall(f'PASS {password}\r\nNICK {username}\r\nUSER {username} 0 * :Test\r\n'.encode())
        response = bytes()
        while b' 001 ' not in response and b' 464 ' not in response and b' ERROR ' not in response:
            data = client.recv(4096)
            if not data:
                break
            response += data
        assert (b' 001 ' in response) == (expected == 'allow'), response
  '';
  saslLogin = pkgs.writeText "soju-sasl-login.py" ''
    import base64, socket, ssl
    ctx = ssl.create_default_context(cafile="${cert}/cert.pem")
    with ctx.wrap_socket(socket.create_connection(('127.0.0.1', 6697)), server_hostname='mireo.home.arpa') as client:
        client.settimeout(10)
        stream = client.makefile('rb')
        def wait_for(token):
            while True:
                line = stream.readline()
                assert line and b' ERROR ' not in line, line
                if token in line:
                    return
        client.sendall(b'CAP LS 302\r\nNICK lucy\r\nUSER lucy 0 * :Test\r\n')
        wait_for(b' CAP * LS ')
        client.sendall(b'CAP REQ :sasl\r\n')
        wait_for(b' ACK ')
        client.sendall(b'AUTHENTICATE PLAIN\r\n')
        wait_for(b'AUTHENTICATE +')
        payload = base64.b64encode(b'\x00lucy\x00fixture-ldap-password')
        client.sendall(b'AUTHENTICATE ' + payload + b'\r\n')
        wait_for(b' 903 ')
        client.sendall(b'CAP END\r\n')
        wait_for(b' 001 ')
  '';
in
assert host.services.soju.enable;
assert host.services.soju.listen == [ ":6697" ];
assert host.services.soju.hostName == "mireo.home.arpa";
assert host.services.soju.messageStoreDriver == "db";
assert lib.hasInfix "auth http http://127.0.0.1:18390/" host.services.soju.extraConfig;
assert lib.hasInfix "enable-user-on-auth true" host.services.soju.extraConfig;
assert host.systemd.services.soju-ldap-auth.environment.LDAP_HOST == "10.8.0.12";
assert host.systemd.services.soju-ldap-auth.environment.LDAP_PORT == "3890";
assert builtins.elem "soju-ldap-auth.service" host.systemd.services.soju.requires;
assert host.services.soju.tlsCertificateKey == "/run/credentials/soju.service/tls-key";
assert builtins.elem 6697 host.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
assert !(builtins.elem 6697 host.networking.firewall.allowedTCPPorts);
assert builtins.elem "br0" host.networking.firewall.trustedInterfaces;
assert builtins.elem "soju.service" host.sops.secrets.home-arpa-wildcard-key.restartUnits;
pkgs.testers.runNixOSTest {
  name = "mireo-soju";
  nodes.machine = { ... }: {
    imports = [ ../hosts/mireo/soju.nix ];
    # This fixture uses only a disposable test key; no production secrets.
    options.sops.secrets = lib.mkOption {
      type = lib.types.attrs;
      default = { };
    };
    config = {
      services.soju.tlsCertificate = lib.mkForce "${cert}/cert.pem";
      systemd.services.soju.serviceConfig.LoadCredential = lib.mkForce [ "tls-key:${cert}/key.pem" ];
      systemd.services.soju-ldap-auth.environment.LDAP_HOST = lib.mkForce "127.0.0.1";
      services.lldap = {
        enable = true;
        silenceForceUserPassResetWarning = true;
        settings = {
          ldap_host = "127.0.0.1";
          ldap_port = 3891;
          ldap_base_dn = "dc=home,dc=arpa";
          ldap_user_pass_file = toString (pkgs.writeText "lldap-fixture-password" "fixture-lldap-password");
        };
      };
      systemd.services.fixture-soju-lldap = {
        wantedBy = [ "multi-user.target" ];
        environment = {
          AUTH_PORT = "18391";
          LDAP_HOST = "127.0.0.1";
          LDAP_PORT = "3891";
        };
        serviceConfig.ExecStart = "${
          pkgs.python3.withPackages (p: [ p.ldap3 ])
        }/bin/python ${../hosts/mireo/soju-ldap-auth.py}";
      };
      services.openldap = {
        enable = true;
        urlList = [ "ldap://127.0.0.1:3890/" ];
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
            olcRootDN = "cn=admin,dc=home,dc=arpa";
            olcRootPW = "fixture-admin-password";
          };
        };
        declarativeContents."dc=home,dc=arpa" = ''
          dn: dc=home,dc=arpa
          objectClass: domain
          dc: home

          dn: ou=people,dc=home,dc=arpa
          objectClass: organizationalUnit
          ou: people

          dn: uid=lucy,ou=people,dc=home,dc=arpa
          objectClass: inetOrgPerson
          uid: lucy
          cn: Lucy
          sn: Fixture
          userPassword: fixture-ldap-password

          dn: uid=newuser,ou=people,dc=home,dc=arpa
          objectClass: inetOrgPerson
          uid: newuser
          cn: New User
          sn: Fixture
          userPassword: fixture-new-password
        '';
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.openssl
        pkgs.python3
      ];
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("openldap.service")
    machine.wait_for_open_port(3890)
    machine.wait_for_unit("lldap.service")
    machine.wait_for_open_port(3891)
    machine.wait_for_unit("fixture-soju-lldap.service")
    machine.wait_for_open_port(18391)
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -u admin:fixture-lldap-password http://127.0.0.1:18391/) = 200")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -u admin:wrong http://127.0.0.1:18391/) = 403")
    machine.wait_for_unit("soju-ldap-auth.service")
    machine.wait_for_unit("soju.service")
    machine.wait_for_open_port(6697)
    # A legacy local password must never bypass LDAP, even for an existing user.
    machine.succeed("sojuctl user create -username lucy -password fixture-local-password")
    machine.succeed("python3 ${login} lucy fixture-local-password deny")
    machine.succeed("python3 ${login} unknown fixture-ldap-password deny")
    machine.succeed("python3 ${login} lucy fixture-ldap-password allow")
    machine.succeed("python3 ${saslLogin}")
    machine.succeed("python3 ${login} newuser fixture-new-password allow")
    machine.succeed("sojuctl user status newuser | grep -q newuser")
    machine.succeed("echo | openssl s_client -connect 127.0.0.1:6697 -servername mireo.home.arpa -verify_hostname mireo.home.arpa -verify_return_error -CAfile ${cert}/cert.pem")
    machine.succeed("test -f /var/lib/soju/soju.db")
    machine.succeed("systemctl restart soju.service")
    machine.wait_for_unit("soju.service")
    machine.succeed("sojuctl user status lucy | grep -q lucy")
    machine.succeed("python3 ${login} lucy fixture-ldap-password allow")
    machine.succeed("systemctl stop openldap.service")
    machine.succeed("python3 ${login} lucy fixture-local-password deny")
    machine.succeed("python3 ${login} lucy fixture-ldap-password deny")
  '';
}
