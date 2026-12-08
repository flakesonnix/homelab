{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  web = import ../data/network/ldap-web.nix;
  guest = name: host.microvm.vms.${name}.config.config;
  grafana = guest "grafana";
  management = guest "management";
  # Synthetic fixture credentials, never production secrets.
  bindPassword = pkgs.writeText "ldap-fixture-bind-password" "fixture-bind-password";
  backend = pkgs.writeText "ldap-backend.py" ''
    from http.server import BaseHTTPRequestHandler, HTTPServer
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            body = ("backend:" + self.headers.get("Remote-User", "") + ":" + self.path).encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(body)
    HTTPServer(("127.0.0.1", 8097), Handler).serve_forever()
  '';
in
assert lib.all (
  name:
  let
    vhost = host.services.caddy.virtualHosts."https://${name}".extraConfig;
  in
  lib.hasInfix "forward_auth" vhost && lib.hasInfix "request_header -Remote-User" vhost
) (lib.attrNames web.gateway);
assert lib.all (
  name:
  let
    short = lib.removeSuffix ".home.arpa" name;
  in
  lib.any (r: lib.hasPrefix "${name},${short},10.8.0.1," r) host.services.dnsmasq.settings.host-record
  && lib.elem name (guest "dns").networking.hosts."10.8.0.1"
) (lib.attrNames (web.gateway // web.native));
assert lib.all (name: lib.hasInfix "ldap-web-only" (guest name).networking.firewall.extraCommands) [
  "nixarr"
  "uptime-kuma"
  "dns"
  "dash"
  "grafana"
  "documents"
  "wiki"
];
assert (guest "nixarr").systemd.services.qui.environment.QUI__AUTH_DISABLED == "true";
assert (guest "nixarr").services.sonarr.settings.auth.method == "External";
assert (guest "nixarr").services.radarr.settings.auth.method == "External";
assert (guest "nixarr").services.prowlarr.settings.auth.method == "External";
pkgs.testers.runNixOSTest {
  name = "ldap-login";
  nodes.machine = { pkgs, ... }: {
    imports = [ ../modules/nixos/sso.nix ];
    virtualisation.memorySize = 4096;
    virtualisation.cores = 4;
    networking.interfaces.lo.ipv4.addresses = [
      {
        address = "10.8.0.12";
        prefixLength = 32;
      }
    ];
    services.caddy.enable = true;
    networking.hosts."127.0.0.1" = [
      "app.home.arpa"
      "other.home.arpa"
      "music.home.arpa"
      "vpn.home.arpa"
    ];
    lucy.services.sso = {
      enable = true;
      ldapAddress = "ldap://127.0.0.1:389";
      bindPasswordFile = toString bindPassword;
      tlsConfig = "internal";
      protectedHosts = {
        "app.home.arpa" = {
          upstream = "http://127.0.0.1:8097";
          publicPaths = [ "/status/*" ];
        };
        "other.home.arpa".upstream = "http://127.0.0.1:8097";
        "vpn.home.arpa" = {
          upstream = "http://127.0.0.1:8097";
          inherit (web.gateway."vpn.home.arpa") allowedGroups;
        };
        "music.home.arpa" = {
          upstream = "http://127.0.0.1:8097";
          inherit (web.gateway."music.home.arpa") loginBypassNetworks;
        };
      };
    };
    services.openldap = {
      enable = true;
      urlList = [
        "ldap://127.0.0.1/"
        "ldap://10.8.0.12:3890/"
      ];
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

        dn: uid=outsider,ou=people,dc=home,dc=arpa
        objectClass: inetOrgPerson
        uid: outsider
        cn: Outsider
        sn: Fixture
        mail: outsider@home.arpa
        userPassword: fixture-outsider-password

        dn: uid=member,ou=people,dc=home,dc=arpa
        objectClass: inetOrgPerson
        uid: member
        cn: Ordinary User
        sn: Fixture
        mail: member@home.arpa
        userPassword: fixture-member-password

        dn: cn=users,ou=groups,dc=home,dc=arpa
        objectClass: groupOfNames
        cn: users
        member: uid=lucy,ou=people,dc=home,dc=arpa
        member: uid=member,ou=people,dc=home,dc=arpa

        dn: cn=admins,ou=groups,dc=home,dc=arpa
        objectClass: groupOfNames
        cn: admins
        member: uid=lucy,ou=people,dc=home,dc=arpa
      '';
    };
    # Exercise the actual production settings, runtime renderer and patched
    # NetBox package, not just assertions about configuration strings.
    services.grafana = {
      enable = true;
      settings = lib.recursiveUpdate grafana.services.grafana.settings {
        paths.provisioning = "/etc/grafana-provisioning";
        security = {
          # Simulate a pre-existing local account; it must not authenticate.
          disable_initial_admin_creation = false;
          admin_user = "local-only";
          admin_password = "fixture-local-password";
        };
      };
    };
    environment.etc."grafana-secret.key".text = "fixture-grafana-key-not-a-production-secret";
    environment.etc."grafana-provisioning/.keep".text = "";
    systemd.services.grafana.preStart = ''
      install -m0600 /etc/grafana-secret.key /var/lib/grafana/secret.key
    '';
    systemd.services.grafana-secrets-setup = {
      inherit (grafana.systemd.services.grafana-secrets-setup)
        before
        requiredBy
        wantedBy
        script
        serviceConfig
        ;
    };
    environment.etc."ldap-bind-password".text = "fixture-bind-password";
    systemd.services.fixture-ldap-passwords = {
      before = [
        "grafana-secrets-setup.service"
        "netbox.service"
      ];
      requiredBy = [
        "grafana-secrets-setup.service"
        "netbox.service"
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        install -D -m0400 /etc/ldap-bind-password /run/secrets/grafana/ldap-bind-password
        install -D -o netbox -g netbox -m0400 /etc/ldap-bind-password /run/netbox/ldap-bind-password
      '';
    };
    services.netbox = {
      enable = true;
      inherit (management.services.netbox) package ldapConfigFile;
      settings = lib.getAttrs [
        "ALLOWED_HOSTS"
        "CSRF_TRUSTED_ORIGINS"
        "CSRF_COOKIE_SECURE"
        "SESSION_COOKIE_SECURE"
        "REMOTE_AUTH_ENABLED"
        "REMOTE_AUTH_AUTO_CREATE_USER"
        "REMOTE_AUTH_BACKEND"
      ] management.services.netbox.settings;
      bind = "127.0.0.1:8000";
    };
    # A fresh NetBox database runs its full historical schema migrations.
    # Slow/contended CI hosts can exceed the upstream ten-minute limit.
    systemd.services.netbox.serviceConfig.TimeoutStartSec = lib.mkForce "20min";
    services.postgresql.settings = {
      fsync = false;
      synchronous_commit = "off";
      full_page_writes = false;
    };
    environment.etc."netbox-ldap-test.py".text = ''
      from types import SimpleNamespace
      from django.conf import settings
      from django.contrib.auth import authenticate, get_user_model

      # NetBox's login-failure signal expects a request with META, even in a
      # shell; an empty fake request keeps the test independent of HTTP.
      request = SimpleNamespace(META={})
      assert settings.AUTHENTICATION_BACKENDS == ["netbox.authentication.LDAPBackend"]
      User = get_user_model()
      local, _ = User.objects.get_or_create(username="local-only")
      local.set_password("fixture-local-password")
      local.save()
      assert authenticate(request=request, username="local-only", password="fixture-local-password") is None
      user = authenticate(request=request, username="lucy", password="fixture-user-password")
      assert user is not None and user.is_active and user.is_superuser and user.is_staff
      user.set_password("fixture-local-fallback")
      user.save()
      assert authenticate(request=request, username="lucy", password="fixture-local-fallback") is None
      assert authenticate(request=request, username="outsider", password="fixture-outsider-password") is None
      print("Native NetBox LDAP login and local fallback rejection passed")
    '';
    systemd.services.authelia-ldap.after = [ "openldap.service" ];
    systemd.services.test-backend = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${backend}";
    };
    environment.systemPackages = [ pkgs.curl ];
  };
  testScript = ''
    import json
    import shlex

    machine.start()
    for service in ["openldap", "authelia-ldap", "caddy", "test-backend"]:
        machine.wait_for_unit(service + ".service", timeout=90)
    for port in [443, 9091, 8097]:
        machine.wait_for_open_port(port)

    def request(path, options="", host="app.home.arpa"):
        result = machine.succeed(
            "curl --noproxy '*' -ksS --max-time 10 -w '\\n%{http_code}' "
            + options + " " + shlex.quote("https://" + host + path)
        )
        return result.rsplit("\n", 1)

    def login(user, password, cookie, host="app.home.arpa"):
        data = json.dumps({
            "username": user, "password": password, "keepMeLoggedIn": False,
            "targetURL": "https://" + host + "/", "requestMethod": "GET",
        })
        return request(
            "/ldap/api/firstfactor",
            "-H 'Content-Type: application/json' -H 'Origin: https://" + host + "' "
            + "-H 'Referer: https://" + host + "/ldap/' -c " + cookie
            + " --data " + shlex.quote(data),
            host=host,
        )

    with subtest("fail closed, including spoofed identity headers"):
        for headers in ["", "-H 'Remote-User: lucy' -H 'X-Forwarded-User: lucy'"]:
            body, status = request("/private", headers)
            assert status in ["302", "303"], (status, body)
            assert "backend:" not in body
        body, status = request("/ldap/")
        assert status == "200", (status, body)
        _, status = login("lucy", "wrong-password", "/tmp/bad-cookie")
        assert status == "401", status

    with subtest("LDAP password and group grant access, cookie scoped to app"):
        body, status = login("lucy", "fixture-user-password", "/tmp/ldap-cookie")
        assert status == "200", (status, body)
        body, status = request("/private", "-b /tmp/ldap-cookie -H 'Remote-User: forged'")
        assert (status, body) == ("200", "backend:lucy:/private"), (status, body)
        _, status = request("/private", "-b /tmp/ldap-cookie", host="other.home.arpa")
        assert status in ["302", "303"], status
        login("outsider", "fixture-outsider-password", "/tmp/outsider-cookie")
        body, status = request("/private", "-b /tmp/outsider-cookie")
        assert status == "403" and "backend:" not in body, (status, body)

    with subtest("only deliberate public GET endpoints bypass LDAP"):
        body, status = request("/status/example")
        assert status == "200" and body == "backend::/status/example", (status, body)
        body, status = request("/status/example", "-X POST")
        assert status in ["302", "303"] and "backend:" not in body, (status, body)

    with subtest("VPN administration is restricted to the admins group"):
        host = "vpn.home.arpa"
        login("member", "fixture-member-password", "/tmp/vpn-member", host=host)
        body, status = request("/", "-b /tmp/vpn-member -H 'Remote-Groups: admins'", host=host)
        assert status == "403" and "backend:" not in body, (status, body)
        body, status = login("lucy", "fixture-user-password", "/tmp/vpn-admin", host=host)
        assert status == "200", (status, body)
        body, status = request("/", "-b /tmp/vpn-admin", host=host)
        assert (status, body) == ("200", "backend:lucy:/"), (status, body)

    with subtest("Musicbox supports guests and optional real LDAP sessions"):
        body, status = request("/private", "-H 'Remote-User: forged'", host="music.home.arpa")
        assert (status, body) == ("200", "backend::/private"), (status, body)
        body, status = login("lucy", "fixture-user-password", "/tmp/music-cookie", host="music.home.arpa")
        assert status == "200", (status, body)
        body, status = request("/private", "-b /tmp/music-cookie -H 'Remote-User: forged'", host="music.home.arpa")
        assert (status, body) == ("200", "backend:lucy:/private"), (status, body)
        for headers in ["-H 'Cookie: ldap_session=expired'", "-b /tmp/outsider-cookie"]:
            body, status = request("/private", headers, host="music.home.arpa")
            assert (status, body) == ("200", "backend::/private"), (status, body)

    with subtest("native Grafana LDAP works but existing local passwords do not"):
        machine.wait_for_unit("grafana.service", timeout=120)
        machine.wait_for_open_port(3000)
        def grafana_login(user, password):
            payload = shlex.quote(json.dumps({"user": user, "password": password}))
            return machine.succeed(
                "curl -sS -H 'Content-Type: application/json' --data " + payload
                + " -o /tmp/grafana-login-result -w '%{http_code}' http://127.0.0.1:3000/login"
            ).strip()
        assert grafana_login("local-only", "fixture-local-password") == "401"
        assert grafana_login("lucy", "fixture-user-password") == "200"
        assert grafana_login("lucy", "wrong-password") == "401"
        assert grafana_login("outsider", "fixture-outsider-password") != "200"

    with subtest("native NetBox LDAP and group mapping, never local fallback"):
        machine.wait_for_unit("netbox.service", timeout=1200)
        machine.succeed("netbox-manage shell --command 'exec(open(\"/etc/netbox-ldap-test.py\").read())'")

    with subtest("LDAP outage rejects new logins without a local fallback"):
        machine.succeed("systemctl stop openldap.service")
        _, status = login("lucy", "fixture-user-password", "/tmp/outage-cookie")
        assert status != "200", status
        assert grafana_login("local-only", "fixture-local-password") == "401"
        assert grafana_login("lucy", "fixture-user-password") != "200"
        machine.succeed(
            "netbox-manage shell --command 'from django.contrib.auth import authenticate; "
            "from types import SimpleNamespace; "
            'assert authenticate(request=SimpleNamespace(META={}), username="lucy", '
            'password="fixture-local-fallback") is None'
            "'"
        )

    with subtest("auth outage never opens backend"):
        machine.succeed("systemctl stop authelia-ldap.service")
        body, status = request("/private", "-b /tmp/ldap-cookie")
        assert status in ["502", "503"], (status, body)
        body, status = request("/private", host="music.home.arpa")
        assert (status, body) == ("200", "backend::/private"), (status, body)
  '';
}
