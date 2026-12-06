{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  public = pkgs.runCommand "mastodon-public-fixture" { } ''
    mkdir -p "$out"/{packs,assets,emoji,avatars}
    printf 'console.log("mastodon-fixture");\n' > "$out/packs/app.js"
    printf 'body { color: red; }\n' > "$out/assets/app.css"
    printf 'emoji-fixture' > "$out/emoji/1f600.svg"
    printf 'avatar-fixture' > "$out/avatars/original.png"
    printf 'self.addEventListener("fetch", () => {});\n' > "$out/packs/sw.js"
    ln -s packs/sw.js "$out/sw.js"
    printf 'User-agent: *\n' > "$out/robots.txt"
    gzip -k "$out/packs/app.js"
  '';
  vhost = host.services.caddy.virtualHosts."http://cuddles.jetzt";
  fixtureVhost = vhost // {
    extraConfig =
      lib.replaceStrings [ "${host.services.mastodon.package}/public" ] [ "${public}" ]
        vhost.extraConfig;
  };
  backend = pkgs.writeText "mastodon-proxy-backend.py" ''
    import json
    import socketserver
    import sys
    from http.server import BaseHTTPRequestHandler, HTTPServer

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            body = json.dumps({
                "path": self.path,
                "host": self.headers.get("Host"),
                "proto": self.headers.get("X-Forwarded-Proto"),
            }).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    if len(sys.argv) > 1:
        server = socketserver.UnixStreamServer(sys.argv[1], Handler)
    else:
        server = HTTPServer(("127.0.0.1", 3000), Handler)
    server.serve_forever()
  '';
in
assert lib.elem "mastodon" host.systemd.services.caddy.serviceConfig.SupplementaryGroups;
assert fixtureVhost.extraConfig != vhost.extraConfig;
# Static routes must precede the backend fallback regardless of module order.
assert lib.hasPrefix "# Rails does not serve public assets" vhost.extraConfig;
pkgs.testers.runNixOSTest {
  name = "mastodon-proxy";
  nodes.machine = {
    environment.systemPackages = [ pkgs.curl ];
    users.groups.mastodon = { };
    users.users.mastodon = {
      isSystemUser = true;
      group = "mastodon";
    };
    services.caddy = {
      enable = true;
      virtualHosts."http://cuddles.jetzt" = fixtureVhost;
    };
    # No users.groups.mastodon.members shortcut: exercise the unit's group.
    systemd.services.caddy.serviceConfig.SupplementaryGroups =
      host.systemd.services.caddy.serviceConfig.SupplementaryGroups;
    systemd.tmpfiles.rules = [
      "d /var/lib/mastodon 0750 mastodon mastodon -"
      "d /var/lib/mastodon/public-system 0750 mastodon mastodon -"
      "f /var/lib/mastodon/public-system/fixture.png 0640 mastodon mastodon - media-fixture"
    ];
    systemd.services.test-web = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        User = "mastodon";
        ExecStart = "${pkgs.python3}/bin/python3 ${backend}";
      };
    };
    systemd.services.test-streaming = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        User = "mastodon";
        Group = "mastodon";
        RuntimeDirectory = "mastodon-streaming";
        RuntimeDirectoryMode = "0750";
        UMask = "0007";
        ExecStart = "${pkgs.python3}/bin/python3 ${backend} /run/mastodon-streaming/streaming-1.socket";
      };
    };
  };
  testScript = ''
    import json

    machine.start()
    for unit in ["caddy.service", "test-web.service", "test-streaming.service"]:
        machine.wait_for_unit(unit)
    machine.wait_for_open_port(80)
    machine.wait_for_open_port(3000)
    machine.wait_until_succeeds("test -S /run/mastodon-streaming/streaming-1.socket")
    curl = "curl --fail --silent --show-error -H 'Host: cuddles.jetzt' http://127.0.0.1"

    with subtest("public assets bypass Rails, including symlinks and root files"):
        for path, expected in {
            "/packs/app.js": 'console.log("mastodon-fixture");',
            "/assets/app.css": "body { color: red; }",
            "/emoji/1f600.svg": "emoji-fixture",
            "/avatars/original.png": "avatar-fixture",
            "/sw.js": 'self.addEventListener("fetch", () => {});',
            "/robots.txt": "User-agent: *",
        }.items():
            assert machine.succeed(f"{curl}{path}").strip() == expected

    with subtest("precompressed JavaScript preserves its MIME type"):
        headers = machine.succeed(f"{curl}/packs/app.js -I -H 'Accept-Encoding: gzip'").lower()
        assert "content-encoding: gzip" in headers, headers
        assert "content-type: text/javascript" in headers, headers

    with subtest("Caddy can traverse private Mastodon media and socket directories"):
        assert machine.succeed(f"{curl}/system/fixture.png").strip() == "media-fixture"
        response = json.loads(machine.succeed(f"{curl}/api/v1/streaming/health"))
        assert response["path"] == "/api/v1/streaming/health", response

    with subtest("dynamic routes keep their HTTPS forwarding headers"):
        for path in ["/", "/auth/sign_in", "/api/v2/instance", "/.well-known/webfinger?resource=fixture"]:
            response = json.loads(machine.succeed(f"{curl}'{path}'"))
            assert response == {"path": path, "host": "cuddles.jetzt", "proto": "https"}, response
  '';
}
