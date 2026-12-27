{ pkgs, self }:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.communication.config.config;
  settings = guest.services.matrix-synapse.settings;
  ldapModules = settings.modules or [ ];
  ldapProvider = builtins.head ldapModules;
  turnDenyRules = pkgs.lib.concatStringsSep "\n" (
    pkgs.lib.filter (line: pkgs.lib.hasPrefix "denied-peer-ip=" line) (
      pkgs.lib.splitString "\n" (builtins.readFile ../hosts/gelbetasse/matrix-turn.conf)
    )
  );
in
# LDAP (LLDAP) is the only login provider; no OIDC or local passwords.
assert builtins.length ldapModules == 1;
assert ldapProvider.module == "ldap_auth_provider.LdapAuthProviderModule";
assert pkgs.lib.hasInfix "ldap-bind-password" ldapProvider.config.bind_password_file;
assert !(settings ? oidc_providers) || settings.oidc_providers == [ ];
assert pkgs.lib.any (p: pkgs.lib.hasInfix "ldap" (builtins.toString p)) (
  guest.services.matrix-synapse.plugins or [ ]
);
assert pkgs.lib.any (
  cred: pkgs.lib.hasInfix "ldap-bind-password:" cred
) guest.systemd.services.matrix-synapse.serviceConfig.LoadCredential;
assert
  !(pkgs.lib.any (
    cred: pkgs.lib.hasInfix "matrix-oidc-secret" cred
  ) guest.systemd.services.matrix-synapse.serviceConfig.LoadCredential);
assert host.sops.templates ? "communication/lldap-bind-password";
assert !(host.sops.templates ? "communication/matrix-oidc-secret");
assert !settings.password_config.localdb_enabled;
assert !settings.enable_registration;
pkgs.testers.runNixOSTest {
  name = "matrix-nix2twink";
  # 900 like the other heavy VM tests (300 flaked under parallel load).
  globalTimeout = 900;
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
      inherit (guest.services.matrix-synapse) plugins extraConfigFiles;
      settings = {
        inherit (guest.services.matrix-synapse.settings)
          password_config
          modules
          turn_uris
          turn_user_lifetime
          turn_allow_guests
          experimental_features
          max_event_delay_duration
          matrix_rtc
          ;
        # The bridges are not enabled in this test guest, so their
        # module-generated registrations under /var/lib/mautrix-* do
        # not exist here; keep only the credential-loaded ones (rtc +
        # WhatsApp double-puppeting), which the fixture below provides.
        app_service_config_files = builtins.filter (
          path: pkgs.lib.hasPrefix "/run/credentials/" path
        ) guest.services.matrix-synapse.settings.app_service_config_files;
      };
    };
    networking.hosts."127.0.0.1" = [ "turn.nix2twink.gay" ];
    services.coturn = {
      enable = true;
      realm = "turn.nix2twink.gay";
      listening-ips = [ "127.0.0.1" ];
      relay-ips = [ "192.0.2.10" ];
      use-auth-secret = true;
      static-auth-secret = "matrix-turn-test-secret";
      no-tls = true;
      no-dtls = true;
      no-cli = true;
      extraConfig = ''
        ${turnDenyRules}
        relay-threads=1
      '';
    };
    networking.interfaces.lo.ipv4.addresses = [
      {
        address = "192.0.2.10";
        prefixLength = 32;
      }
    ];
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
        printf '%s' '{"turn_shared_secret":"matrix-turn-test-secret"}' \
          > /run/secrets/communication/turn.yaml
        chmod 0400 /run/secrets/communication/turn.yaml
        cat > /run/secrets/communication/rtc-registration.yaml <<'EOF'
        {"id":"matrixrtc","as_token":"fixture-as","hs_token":"fixture-hs","sender_localpart":"_matrixrtc","namespaces":{"users":[{"exclusive":false,"regex":".*"}]},"url":null,"io.element.msc4502.scopes":["urn:matrix:client:io.element.msc4502:rooms:is_joined"],"io.element.msc4512.proxy_prefix":"rtc/livekit","io.element.msc4512.proxy_url":"https://rtc.nix2twink.gay"}
        EOF
        chmod 0400 /run/secrets/communication/rtc-registration.yaml
        cat > /run/secrets/communication/whatsapp-doublepuppet-registration.yaml <<'EOF'
        {"id":"doublepuppet","as_token":"fixture-dp-as","hs_token":"fixture-dp-hs","sender_localpart":"doublepuppet","rate_limited":false,"namespaces":{"users":[{"exclusive":false,"regex":"@.*:nix2twink\\.gay"}]},"url":null}
        EOF
        chmod 0400 /run/secrets/communication/whatsapp-doublepuppet-registration.yaml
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
    import base64
    import hashlib
    import hmac
    import re
    import shlex

    machine.start()
    for unit in ["postgresql.service", "lldap.service", "matrix-synapse.service", "caddy.service", "coturn.service"]:
        machine.wait_for_unit(unit)
    machine.wait_for_open_port(8008)

    def request(path, data=None, hostname="nix2twink.gay", token=None):
        args = ""
        if token is not None:
            args += " -H " + shlex.quote("Authorization: Bearer " + token)
        if data is not None:
            args += " -H 'Content-Type: application/json' --data " + shlex.quote(json.dumps(data))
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
        discovery = request("/.well-known/matrix/client")
        assert discovery["m.homeserver"]["base_url"] == "https://nix2twink.gay"
        assert discovery["org.matrix.msc4143.rtc_foci"][0]["livekit_service_url"] == "https://rtc.nix2twink.gay/livekit/jwt"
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

    with subtest("Element X password login supports native sliding sync"):
        assert "m.login.password" in [flow["type"] for flow in request("/_matrix/client/v3/login")["flows"]]
        versions = request("/_matrix/client/versions")
        assert versions["unstable_features"]["org.matrix.simplified_msc3575"]
        sync_path = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync"
        sync_body = {
            "lists": {"all": {"ranges": [[0, 19]], "required_state": [["m.room.name", ""]], "timeline_limit": 1}},
            "extensions": {"to_device": {"enabled": True}, "e2ee": {"enabled": True}},
        }
        initial = request(sync_path, sync_body, token=login["access_token"])
        assert initial["pos"] and "all" in initial["lists"]
        incremental = request(sync_path + "?pos=" + initial["pos"], sync_body, token=login["access_token"])
        assert incremental["pos"]
        transports = request("/_matrix/client/unstable/org.matrix.msc4143/rtc/transports", token=login["access_token"])
        assert transports["rtc_transports"][0]["livekit_service_url"] == "https://rtc.nix2twink.gay/livekit/jwt"

    with subtest("authenticated users get expiring TURN credentials that relay packets"):
        turn = request("/_matrix/client/v3/voip/turnServer", token=login["access_token"])
        assert turn["uris"] == ${builtins.toJSON guest.services.matrix-synapse.settings.turn_uris}
        assert turn["uris"] == ["turns:turn.nix2twink.gay:443?transport=tcp"]
        assert 0 < turn["ttl"] <= 3600
        expected = base64.b64encode(hmac.new(
            b"matrix-turn-test-secret", turn["username"].encode(), hashlib.sha1
        ).digest()).decode()
        assert hmac.compare_digest(turn["password"], expected)
        machine.succeed("curl -sS -o /dev/null -w '%{http_code}' -H 'Host: nix2twink.gay' http://127.0.0.1/_matrix/client/v3/voip/turnServer | grep -Fx 401")
        for transport in ["", "-t"]:
            output = machine.succeed(
                "timeout 20 ${pkgs.coturn}/bin/turnutils_uclient -y -c -m 1 -n 5 "
                + transport + " -u " + shlex.quote(turn["username"])
                + " -w " + shlex.quote(turn["password"]) + " turn.nix2twink.gay"
            )
            assert re.search(r"Total lost packets\s+0\b", output), output
        machine.fail(
            "timeout 10 ${pkgs.coturn}/bin/turnutils_uclient -y -c -m 1 -n 1 -u "
            + shlex.quote(turn["username"]) + " -w invalid-credential turn.nix2twink.gay"
        )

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
