{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.wiki.config.config;
  site = guest.services.dokuwiki.sites."wiki.home.arpa";
  attachment = "${pkgs.dokuwiki}/share/dokuwiki/lib/tpl/dokuwiki/images/logo.png";
  # Stand-in for the oauth2-proxy forward-auth endpoint (real gateway needs
  # a Pocket ID issuer). Answers /sso/oauth2/auth with 202 + identity
  # headers for fixture session cookies, 401 otherwise.
  ssoStub = pkgs.writeText "sso-forward-auth-stub.py" ''
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    PRINCIPALS = {
        "fixture-lucy": ("lucy", "lucy@home.arpa", "admins,users"),
        "fixture-writer": ("writer", "writer@home.arpa", "users"),
    }

    class Handler(BaseHTTPRequestHandler):
        def _handle(self):
            if self.path.split("?", 1)[0] != "/sso/oauth2/auth":
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            identity = None
            for part in self.headers.get("Cookie", "").split(";"):
                part = part.strip()
                if part.startswith("_oauth2_proxy="):
                    identity = PRINCIPALS.get(part.split("=", 1)[1])
            if identity is None:
                self.send_response(401)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            user, email, groups = identity
            self.send_response(202)
            self.send_header("X-Auth-Request-User", user)
            self.send_header("X-Auth-Request-Email", email)
            self.send_header("X-Auth-Request-Groups", groups)
            self.send_header("Content-Length", "0")
            self.end_headers()
        do_GET = _handle
        do_HEAD = _handle

    ThreadingHTTPServer(("127.0.0.1", 9091), Handler).serve_forever()
  '';
in
assert host.microvm.vms.wiki.autostart;
assert guest.services.dokuwiki.webserver == "caddy";
assert !guest.services.nginx.enable;
assert site.settings.useacl && site.settings.authtype == "authgateway";
assert site.settings.superuser == "@admins";
assert site.usersFile == null && !site.pluginsConfig.authplain;
assert site.settings.template == "cyberdeck";
assert builtins.length site.templates == 1;
assert site.pluginsConfig.translation;
assert site.settings.plugin.translation.translations == "en";
assert site.settings.plugin.translation.translateui;
assert !site.settings.plugin.translation.redirectstart;
assert site.stateDir == "/var/lib/dokuwiki/data";
assert lib.elem "d ${site.stateDir} 0750 dokuwiki caddy - -" guest.systemd.tmpfiles.rules;
assert lib.hasInfix "php_fastcgi" guest.services.caddy.virtualHosts."wiki.home.arpa".extraConfig;
assert lib.hasSuffix ":8080" guest.services.caddy.virtualHosts."wiki.home.arpa".hostName;
assert lib.hasInfix "web-only" guest.networking.firewall.extraCommands;
# The wiki guest trusts Remote-* headers with local login disabled,
# so the host vhost strips client-supplied identity headers and
# mints them via ldap-guard forward_auth (SSO gateway retired
# 2026-12-23; plain-proxy interlude reverted 2026-12-27). The VM
# test below stubs the same guard shape to pin the authgateway plugin.
assert lib.hasInfix "request_header -Remote-User"
  host.services.caddy.virtualHosts."https://wiki.home.arpa".extraConfig;
assert lib.hasInfix "forward_auth 127.0.0.1:9099"
  host.services.caddy.virtualHosts."https://wiki.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy ${(import ../hosts/mireo/vm-ips.nix).wiki}:8080"
  host.services.caddy.virtualHosts."https://wiki.home.arpa".extraConfig;
assert lib.elem "wiki.intrnl.home.arpa,wiki.home.arpa,wiki,10.8.0.1,fd00:cafe:1::1"
  host.services.dnsmasq.settings.host-record;
assert lib.elem "wiki.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."10.8.0.1";
assert lib.any (
  volume:
  volume.image == "wiki-data.img" && volume.mountPoint == "/var/lib/dokuwiki" && volume.size == 4096
) guest.microvm.volumes;
assert lib.elem "microvm-virtiofsd@wiki.service" host.systemd.services.wiki-host-keys.before;
assert !lib.any (share: lib.hasPrefix "/data" share.source) guest.microvm.shares;
pkgs.testers.runNixOSTest {
  name = "dokuwiki";
  nodes = {
    machine = {
      imports = [
        ../hosts/mireo/wiki-service.nix
      ];
      virtualisation.memorySize = 2048;
      virtualisation.emptyDiskImages = [ 512 ];
      virtualisation.fileSystems."/var/lib/dokuwiki" = {
        device = "/dev/vdb";
        fsType = "ext4";
        autoFormat = true;
      };
      systemd.tmpfiles.rules = [ "d /var/lib/dokuwiki 0750 dokuwiki caddy - -" ];
      # Reproduce the first-deploy failure: an existing root-owned data
      # directory beneath the user-owned volume. Do not reset it on reboot.
      systemd.services.wiki-volume-fixture = {
        before = [ "systemd-tmpfiles-setup.service" ];
        requiredBy = [ "systemd-tmpfiles-setup.service" ];
        after = [
          "local-fs.target"
          "systemd-sysusers.service"
        ];
        unitConfig.DefaultDependencies = false;
        serviceConfig.Type = "oneshot";
        script = ''
          if [ ! -e /var/lib/dokuwiki/data ]; then
            install -d -o root -g root -m 0755 /var/lib/dokuwiki/data
          fi
          install -d -o dokuwiki -g caddy -m 0750 /var/lib/dokuwiki
        '';
      };
      networking.interfaces.lo.ipv4.addresses = [
        {
          address = "10.8.0.1";
          prefixLength = 32;
        }
      ];
      networking.firewall.allowedTCPPorts = [
        443
        8080
      ];
      networking.hosts."127.0.0.1" = [ "wiki.home.arpa" ];
      # Unlike the production guest, this node also terminates TLS. Keep
      # certificate automation enabled for its throwaway internal CA.
      services.caddy.globalConfig = lib.mkForce ''
        auto_https disable_redirects
      '';
      # Guard stand-in: this vhost mirrors the production ldap-guard
      # shape (strip browser identity headers, forward-auth, copy
      # headers) against the stub auth server below. Production
      # wiring is pinned by the asserts above and tests/paperless.nix.
      services.caddy.virtualHosts."https://wiki.home.arpa".extraConfig = ''
        tls internal
        route {
          request_header -Remote-User
          request_header -Remote-Groups
          request_header -Remote-Email
          request_header -Remote-Name
          request_header -X-Auth-Request-User
          request_header -X-Auth-Request-Groups
          request_header -X-Auth-Request-Email
          handle /sso/* {
            reverse_proxy 127.0.0.1:9091
          }
          handle {
            forward_auth 127.0.0.1:9091 {
              uri /sso/oauth2/auth
              copy_headers X-Auth-Request-User X-Auth-Request-Email X-Auth-Request-Groups
            }
            # Mirror the production gateway: consumers (authgateway plugin)
            # read the translated Remote-* headers.
            request_header Remote-User {http.request.header.X-Auth-Request-User}
            request_header Remote-Groups {http.request.header.X-Auth-Request-Groups}
            request_header Remote-Email {http.request.header.X-Auth-Request-Email}
            reverse_proxy http://10.8.0.1:8080 {
              header_up Host wiki.home.arpa
            }
          }
        }
      '';
      systemd.services.test-sso-auth = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${ssoStub}";
      };
      environment.systemPackages = [ pkgs.curl ];
    };
    client = {
      environment.systemPackages = [ pkgs.curl ];
      networking.hosts."192.168.1.2" = [
        "wiki.home.arpa"
        "machine"
      ];
    };
  };
  testScript = ''
    import json
    import re
    import shlex
    from urllib.parse import parse_qs, unquote, urlencode

    start_all()

    def wait_for_wiki():
        for unit in ["test-sso-auth", "wiki-seed", "phpfpm-dokuwiki-wiki.home.arpa",
                     "caddy"]:
            machine.wait_for_unit(unit + ".service")
        for port in [443, 8080, 9091]:
            machine.wait_for_open_port(port)

    def request(path, options="", cookie=None, data=None):
        base = (
            "curl --noproxy '*' -ksS --max-time 10 --connect-to "
            "wiki.home.arpa:443:machine:443 -w '\\n%{http_code}' "
        )
        if cookie:
            base += "-b " + shlex.quote(cookie) + " -c " + shlex.quote(cookie) + " "
        base += options + " "
        base += "--data " + shlex.quote(data) + " " if data else ""
        result = client.succeed(base + shlex.quote("https://wiki.home.arpa" + path))
        return result.rsplit("\n", 1)

    # The stub forward-auth server only knows fixture session cookies;
    # login() seeds the curl jar with the matching _oauth2_proxy cookie
    # (and rejects unknown fixture credentials like a real password check).
    PRINCIPALS = {
        ("lucy", "fixture-user-password"): "fixture-lucy",
        ("writer", "fixture-writer-password"): "fixture-writer",
    }

    def login(user, password, cookie):
        identity = PRINCIPALS.get((user, password))
        if identity is None:
            return "", "401"
        client.succeed(
            "printf '#HttpOnly_wiki.home.arpa\\tTRUE\\t/\\tTRUE\\t0\\t_oauth2_proxy\\t"
            + identity + "\\n' > " + shlex.quote(cookie)
        )
        return "", "200"

    wait_for_wiki()
    with subtest("mounted volume repairs root-owned data directory before seeding"):
        machine.succeed("mountpoint -q /var/lib/dokuwiki")
        for path in ["/var/lib/dokuwiki", "/var/lib/dokuwiki/data",
                     "/var/lib/dokuwiki/data/pages"]:
            machine.succeed("stat -c '%U:%G:%a' " + path + " | grep -Fx dokuwiki:caddy:750")
        machine.succeed(
            "systemctl show systemd-tmpfiles-setup.service -p ExecMainStatus --value | grep -Fx 0"
        )

    with subtest("SSO required, spoofed headers and direct guest access rejected"):
        for headers in ["", "-H 'X-Auth-Request-User: lucy' -H 'X-Auth-Request-Groups: admins'",
                        "-H 'Remote-User: lucy' -H 'Remote-Groups: admins'"]:
            body, status = request("/", headers)
            assert status in ["401", "302", "303"] and "Willkommen" not in body, (status, body)
            body, status = request("/doku.php?id=en:start", headers)
            assert status in ["401", "302", "303"] and "Welcome to the Homelab Wiki" not in body, status
        _, status = login("lucy", "wrong-password", "/tmp/bad-cookie")
        assert status == "401", status
        client.fail("curl -fsS --max-time 3 "
                    "-H 'Host: wiki.home.arpa' -H 'Remote-User: lucy' "
                    "-H 'Remote-Groups: admins' http://machine:8080/")
        body = machine.succeed(
            "curl -sS "
            "-H 'Host: wiki.home.arpa' -H 'Remote-User: lucy' "
            "-H 'Remote-Groups: admins' http://127.0.0.1:8080/"
        )
        assert "Willkommen im Homelab-Wiki" not in body and "do=admin" not in body, body
        assert "Zugang verweigert" in body, body

    with subtest("SSO identities, admin mapping, sensitive files blocked"):
        body, status = login("lucy", "fixture-user-password", "/tmp/admin-cookie")
        assert status == "200", (status, body)
        body, status = request("/", "-H 'X-Auth-Request-User: forged'", "/tmp/admin-cookie")
        assert status == "200" and "Willkommen im Homelab-Wiki" in body, (status, body)
        assert "do=admin" in body and "lucy" in body
        for path in ["/conf/local.php", "/data/pages/start.txt", "/data/pages/en/start.txt", "/inc/init.php",
                     "/bin/indexer.php", "/vendor/autoload.php", "/install.php"]:
            _, status = request(path, cookie="/tmp/admin-cookie")
            assert status == "404", (path, status)
        body, status = login("writer", "fixture-writer-password", "/tmp/writer-cookie")
        assert status == "200", (status, body)
        body, status = request("/", cookie="/tmp/writer-cookie")
        assert status == "200" and "do=admin" not in body, (status, body)

    with subtest("nested handbook pages, navigation and custom theme render"):
        body, status = request("/doku.php?id=netzwerk:dns", cookie="/tmp/writer-cookie")
        assert status == "200" and "DNS und DHCP" in body, (status, body)
        assert "betrieb:deployment" in body and "referenz:adressen" in body, body
        assert "lib/tpl/cyberdeck/" in body, body
        css_links = re.findall(r'href="([^"]*lib/exe/css.php[^"]*)"', body)
        assert css_links, body
        from html import unescape
        from urllib.parse import urlsplit
        css_url = urlsplit(unescape(css_links[0]))
        css, status = request(css_url.path + "?" + css_url.query, cookie="/tmp/writer-cookie")
        assert status == "200" and "--deck-panel" in css and "#7df9ff" in css, (status, css[:2000])
        assert "fatal error" not in css and "Syntax Error" not in css and "<html" not in css, css[:2000]
        logo, status = request("/lib/tpl/cyberdeck/images/logo.svg", cookie="/tmp/writer-cookie")
        assert status == "200" and "<svg" in logo, (status, logo)
        certificate, status = request(
            "/lib/tpl/cyberdeck/downloads/lucy-ca.crt", cookie="/tmp/writer-cookie"
        )
        expected_certificate = machine.succeed("cat ${../pkgs/lucy-ca/root.crt}")
        assert status == "200" and certificate.strip() == expected_certificate.strip(), status
        assert "PRIVATE KEY" not in certificate
        body, status = request("/doku.php?id=anleitungen:musik", cookie="/tmp/writer-cookie")
        assert status == "200" and "Direkt abspielen" in body and "SoundCloud" in body, status
        for guide in ["ubuntu", "fedora", "firefox", "zertifikate", "drucken", "sync"]:
            body, status = request("/doku.php?id=anleitungen:" + guide, cookie="/tmp/writer-cookie")
            assert status == "200" and "Dieses Thema existiert noch nicht" not in body, (guide, status)
        machine.succeed(
            "stat -c '%U:%G:%a' /var/lib/dokuwiki/data/pages/netzwerk | grep -Fx dokuwiki:caddy:750"
        )

    with subtest("DE/EN switch stays on the same page and translates navigation and UI"):
        def language_targets(body):
            switcher = re.search(r'<nav class="deck-language-switcher".*?</nav>', body, re.S)
            assert switcher, body
            return {
                parse_qs(urlsplit(unescape(link)).query).get("id", ["start"])[0]
                for link in re.findall(r'href="([^"]+)"', switcher.group())
            }

        body, status = request("/doku.php?id=en:netzwerk:dns", cookie="/tmp/writer-cookie")
        assert status == "200" and '<html lang="en"' in body and "DNS and DHCP" in body, body
        assert language_targets(body) == {"netzwerk:dns"}, language_targets(body)
        assert "betrieb:deployment" in unquote(body) and "Build &amp; deploy" in body, body
        assert "Knowledge" in body and "lang=en" in body, body
        logo = re.search(r'<h1 class="logo">.*?</h1>', body, re.S)
        assert logo and "en:start" in unquote(logo.group()), body
        body, status = request("/doku.php?id=netzwerk:dns", cookie="/tmp/writer-cookie")
        assert status == "200" and '<html lang="de"' in body and "DNS und DHCP" in body, body
        assert language_targets(body) == {"en:netzwerk:dns"}, language_targets(body)
        assert "Build &amp; Deploy" in body, body
        assert "Wissen" in body and "lang=de" in body, body
        logo = re.search(r'<h1 class="logo">.*?</h1>', body, re.S)
        assert logo and 'id=start"' in unquote(logo.group()), body
        body, status = request("/doku.php?id=en:anleitungen:musik", cookie="/tmp/writer-cookie")
        assert status == "200" and "Playing music" in body and "SoundCloud" in body
        assert language_targets(body) == {"anleitungen:musik"}
        body, status = request("/doku.php?id=en:start", "-H 'Accept-Language: de-DE,de;q=0.9'",
                               "/tmp/writer-cookie")
        assert status == "200" and '<html lang="en"' in body, body

    with subtest("ordinary SSO user edits pages and uploads media"):
        body, status = request("/doku.php?id=start&do=edit", cookie="/tmp/writer-cookie")
        assert status == "200", (status, body)
        match = re.search(r'name="sectok" value="([^"]+)"', body)
        assert match is not None
        token = match.group(1)
        data = urlencode({
            "id": "start", "do": "save", "sectok": token,
            "wikitext": "====== Persistent wiki edit ======\nSaved through SSO.\n",
            "summary": "Regression fixture",
        })
        body, status = request("/doku.php", cookie="/tmp/writer-cookie", data=data)
        assert status in ["200", "302", "303"], (status, body)
        body, status = request("/doku.php?id=start&do=export_raw", cookie="/tmp/writer-cookie")
        assert status == "200" and "Persistent wiki edit" in body, (status, body)
        body, status = request(
            "/lib/exe/ajax.php?call=mediaupload",
            "-F 'qqfile=@${attachment};filename=attachment.png;type=image/png' -F ns= "
            + "-F sectok=" + shlex.quote(token),
            "/tmp/writer-cookie",
        )
        assert status == "200" and json.loads(body).get("success"), (status, body)
        machine.succeed("cmp ${attachment} /var/lib/dokuwiki/data/media/attachment.png")
        machine.succeed("test -n \"$(find /var/lib/dokuwiki/data/attic -type f -print -quit)\"")

    with subtest("English edits do not replace the German original"):
        body, status = request(
            "/doku.php?id=en:anleitungen:musik&do=edit", cookie="/tmp/writer-cookie"
        )
        assert status == "200"
        match = re.search(r'name="sectok" value="([^"]+)"', body)
        assert match is not None
        token = match.group(1)
        data = urlencode({
            "id": "en:anleitungen:musik", "do": "save", "sectok": token,
            "wikitext": "====== Persistent English edit ======\nSaved through SSO.\n",
            "summary": "English persistence fixture",
        })
        _, status = request("/doku.php", cookie="/tmp/writer-cookie", data=data)
        assert status in ["200", "302", "303"], status
        machine.succeed(
            "cmp ${../hosts/mireo/wiki-pages/anleitungen/musik.txt} "
            "/var/lib/dokuwiki/data/pages/anleitungen/musik.txt"
        )

    with subtest("recursive seeding preserves edited and empty pages and restores missing pages"):
        machine.succeed(
            "printf 'Nested user edit\\n' > /var/lib/dokuwiki/data/pages/netzwerk/dns.txt; "
            "truncate -s 0 /var/lib/dokuwiki/data/pages/netzwerk/ipv6.txt; "
            "truncate -s 0 /var/lib/dokuwiki/data/pages/en/netzwerk/ipv6.txt; "
            "rm /var/lib/dokuwiki/data/pages/hilfe/wiki.txt /var/lib/dokuwiki/data/pages/en/hilfe/wiki.txt"
        )
        for _ in range(2):
            machine.succeed("systemctl restart wiki-seed.service")
            machine.wait_for_unit("phpfpm-dokuwiki-wiki.home.arpa.service")
            machine.succeed("grep -Fx 'Nested user edit' /var/lib/dokuwiki/data/pages/netzwerk/dns.txt")
            machine.succeed("test ! -s /var/lib/dokuwiki/data/pages/netzwerk/ipv6.txt")
            machine.succeed("test -s /var/lib/dokuwiki/data/pages/hilfe/wiki.txt")
            machine.succeed("test -s /var/lib/dokuwiki/data/pages/en/hilfe/wiki.txt")
            machine.succeed("test ! -s /var/lib/dokuwiki/data/pages/en/netzwerk/ipv6.txt")
            machine.succeed(
                "grep -q 'Persistent English edit' /var/lib/dokuwiki/data/pages/en/anleitungen/musik.txt"
            )
            machine.succeed("grep -q 'Persistent wiki edit' /var/lib/dokuwiki/data/pages/start.txt")

    with subtest("missing identity never reuses a wiki session"):
        body = machine.succeed(
            "curl -sS --interface 10.8.0.1 -c /tmp/backend-cookie "
            "-H 'Host: wiki.home.arpa' -H 'Remote-User: lucy' "
            "-H 'Remote-Groups: admins' http://10.8.0.1:8080/"
        )
        assert "Persistent wiki edit" in body
        body = machine.succeed(
            "curl -sS --interface 10.8.0.1 "
            "-b /tmp/backend-cookie -H 'Host: wiki.home.arpa' "
            "http://10.8.0.1:8080/"
        )
        assert "Persistent wiki edit" not in body and "do=admin" not in body, body
        assert "Zugang verweigert" in body, body

    with subtest("reboot preserves edits, attachments and seed pages"):
        machine.shutdown()
        machine.start()
        wait_for_wiki()
        login("lucy", "fixture-user-password", "/tmp/reboot-cookie")
        body, status = request("/", cookie="/tmp/reboot-cookie")
        assert status == "200" and "Persistent wiki edit" in body, (status, body)
        machine.succeed("test -e /var/lib/dokuwiki/data/pages/betrieb.txt")
        machine.succeed("grep -Fx 'Nested user edit' /var/lib/dokuwiki/data/pages/netzwerk/dns.txt")
        machine.succeed("test ! -s /var/lib/dokuwiki/data/pages/netzwerk/ipv6.txt")
        body, status = request(
            "/doku.php?id=en:anleitungen:musik", cookie="/tmp/reboot-cookie"
        )
        assert status == "200" and "Persistent English edit" in body and '<html lang="en"' in body
        machine.succeed("test ! -s /var/lib/dokuwiki/data/pages/en/netzwerk/ipv6.txt")
        machine.succeed("cmp ${attachment} /var/lib/dokuwiki/data/media/attachment.png")
        machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")

    with subtest("gateway outage fails closed"):
        machine.succeed("systemctl stop test-sso-auth.service")
        body, status = request("/", cookie="/tmp/reboot-cookie")
        assert status in ["502", "503"] and "Persistent wiki edit" not in body, (status, body)
  '';
}
