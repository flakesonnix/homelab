{ pkgs, self }:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.communication.config.config;
in
pkgs.testers.runNixOSTest {
  name = "matrix-nix2twink";
  globalTimeout = 300;
  nodes.machine = { ... }: {
    imports = [
      ../modules/nixos/lucy-services.nix
      ../modules/nixos/matrix.nix
    ];
    virtualisation.memorySize = 2304;
    environment.systemPackages = [ pkgs.curl ];
    lucy.services.matrix = {
      inherit (guest.lucy.services.matrix) enable serverName;
    };
    services.matrix-synapse = {
      inherit (guest.services.matrix-synapse) plugins;
      settings = {
        inherit (guest.services.matrix-synapse.settings) password_config modules;
      };
    };
    # A fixture directory and bind password exercise credential loading without
    # putting production secrets into a Nix store path or the test output.
    services.lldap = {
      enable = true;
      settings = {
        ldap_user_pass = "matrix-test-password";
        ldap_base_dn = "dc=home,dc=arpa";
        ldap_user_email = "admin@example.test";
      };
    };
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "10.8.0.12";
        prefixLength = 24;
      }
      {
        address = "10.8.0.23";
        prefixLength = 24;
      }
    ];
    systemd.services.matrix-test-secret = {
      before = [ "matrix-synapse.service" ];
      requiredBy = [ "matrix-synapse.service" ];
      serviceConfig.Type = "oneshot";
      script = ''
        install -d -m0700 /run/secrets/communication
        printf '%s' matrix-test-password > /run/secrets/communication/lldap-bind-password
        chmod 0400 /run/secrets/communication/lldap-bind-password
      '';
    };
    systemd.services.matrix-synapse.serviceConfig.LoadCredential =
      guest.systemd.services.matrix-synapse.serviceConfig.LoadCredential;
    services.caddy = {
      enable = true;
      virtualHosts."http://nix2twink.gay" = host.services.caddy.virtualHosts."http://nix2twink.gay";
      virtualHosts."http://chat.nix2twink.gay" =
        host.services.caddy.virtualHosts."http://chat.nix2twink.gay";
    };
    system.stateVersion = "25.11";
  };
  testScript = ''
    import json
    import re
    import shlex

    machine.start()
    for unit in ["postgresql.service", "lldap.service", "matrix-synapse.service", "caddy.service"]:
        machine.wait_for_unit(unit)
    machine.wait_for_open_port(8008)

    def request(path, data=None, hostname="nix2twink.gay"):
        args = ""
        if data is not None:
            args = " -H 'Content-Type: application/json' --data " + shlex.quote(json.dumps(data))
        return json.loads(machine.succeed(
            "curl --max-time 20 -fsS -H " + shlex.quote("Host: " + hostname)
            + args + " http://127.0.0.1" + path
        ))

    with subtest("opening the domain leads to a configured browser chat client"):
        headers = machine.succeed("curl -fsSI -H 'Host: nix2twink.gay' http://127.0.0.1/")
        assert "302" in headers
        assert "location: https://chat.nix2twink.gay/" in headers.lower()
        html = machine.succeed("curl -fsS -H 'Host: chat.nix2twink.gay' http://127.0.0.1/")
        assert 'id="matrixchat"' in html
        scripts = re.findall(r'<script[^>]+src="([^"]+)"', html)
        assert scripts
        for script in scripts:
            machine.succeed("curl -fsS -o /dev/null -H 'Host: chat.nix2twink.gay' "
                            + shlex.quote("http://127.0.0.1/" + script.lstrip("/")))
        client = request("/config.json", hostname="chat.nix2twink.gay")
        assert client["default_server_config"]["m.homeserver"] == {
            "base_url": "https://nix2twink.gay", "server_name": "nix2twink.gay"
        }
        assert client["disable_guests"] and client["disable_custom_urls"]
        headers = machine.succeed("curl -fsSI -H 'Host: chat.nix2twink.gay' http://127.0.0.1/config.json")
        assert "cache-control: no-store" in headers.lower()

    with subtest("client and federation discovery use public TLS on 443"):
        assert request("/.well-known/matrix/server") == {"m.server": "nix2twink.gay:443"}
        assert request("/.well-known/matrix/client")["m.homeserver"]["base_url"] == "https://nix2twink.gay"
        machine.succeed("curl -fsSI -H 'Host: nix2twink.gay' http://127.0.0.1/.well-known/matrix/client | grep -i 'access-control-allow-origin: \\*'")
        assert "versions" in request("/_matrix/client/versions")
        assert request("/_matrix/federation/v1/version")["server"]["name"] == "Synapse"
        assert request("/_matrix/key/v2/server")["server_name"] == "nix2twink.gay"
        # Admin API must never be exposed by the public proxy.
        machine.succeed("curl -sS -o /dev/null -w '%{http_code}' -H 'Host: nix2twink.gay' http://127.0.0.1/_synapse/admin/v1/server_version | grep -Fx 404")

    with subtest("public registration and non-directory login are rejected"):
        machine.succeed("curl -sS -H 'Host: nix2twink.gay' -H 'Content-Type: application/json' --data '{}' http://127.0.0.1/_matrix/client/v3/register | grep M_FORBIDDEN")
        machine.succeed("curl -sS -H 'Host: nix2twink.gay' -H 'Content-Type: application/json' --data '{\"type\":\"m.login.password\",\"identifier\":{\"type\":\"m.id.user\",\"user\":\"missing\"},\"password\":\"wrong\"}' http://127.0.0.1/_matrix/client/v3/login | grep M_FORBIDDEN")

    with subtest("directory members can log in and provision their Matrix account"):
        auth = json.loads(machine.succeed(
            "curl -fsS -H 'Content-Type: application/json' --data "
            + shlex.quote(json.dumps({"username": "admin", "password": "matrix-test-password"}))
            + " http://127.0.0.1:17170/auth/simple/login"
        ))

        def graphql(query):
            return json.loads(machine.succeed(
                "curl -fsS -H 'Content-Type: application/json' -H "
                + shlex.quote("Authorization: Bearer " + auth["token"])
                + " --data " + shlex.quote(json.dumps({"query": query}))
                + " http://127.0.0.1:17170/api/graphql"
            ))["data"]

        group = graphql('mutation { createGroup(name:"users") { id } }')["createGroup"]["id"]
        graphql('mutation { addUserToGroup(userId:"admin",groupId:%d) { ok } }' % group)
        login = request("/_matrix/client/v3/login", {
            "type": "m.login.password",
            "identifier": {"type": "m.id.user", "user": "admin"},
            "password": "matrix-test-password",
        })
        assert login["user_id"] == "@admin:nix2twink.gay"

    with subtest("a valid local password cannot bypass directory authentication"):
        password_hash = machine.succeed(
            "${guest.services.matrix-synapse.package}/bin/hash_password -c ${guest.services.matrix-synapse.configFile} -p local-only-password"
        ).strip()
        sql = "UPDATE users SET password_hash='%s' WHERE name='@admin:nix2twink.gay'" % password_hash
        machine.succeed("sudo -u postgres psql -d matrix -v ON_ERROR_STOP=1 -c " + shlex.quote(sql))
        # Clear Synapse's user cache so the inserted local hash is visible.
        machine.succeed("systemctl restart matrix-synapse.service")
        machine.wait_for_unit("matrix-synapse.service")
        machine.succeed("curl --max-time 20 -sS -H 'Host: nix2twink.gay' -H 'Content-Type: application/json' --data '{\"type\":\"m.login.password\",\"identifier\":{\"type\":\"m.id.user\",\"user\":\"admin\"},\"password\":\"local-only-password\"}' http://127.0.0.1/_matrix/client/v3/login | grep M_FORBIDDEN")

    with subtest("database and signing identity survive restart"):
        before = request("/_matrix/key/v2/server")["verify_keys"]
        machine.succeed("systemctl restart postgresql.service matrix-synapse.service")
        machine.wait_for_unit("matrix-synapse.service")
        assert request("/_matrix/key/v2/server")["verify_keys"] == before
        machine.succeed("sudo -u postgres psql -d matrix -Atc 'SELECT count(*) FROM users'")
        machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")
  '';
}
