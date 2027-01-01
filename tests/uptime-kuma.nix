{
  pkgs,
  lib,
  self,
  nixhearth,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.uptime-kuma.config.config;
  slug = host.services.uptime-kuma-sync.statusPage.slug;
  apiPython = pkgs.python3.withPackages (ps: [
    (ps.callPackage (nixhearth.outPath + "/pkgs/uptime-kuma-api2") { })
  ]);
  setup = pkgs.writeText "kuma-status-fixture.py" ''
    from uptime_kuma_api import MonitorType, UptimeKumaApi

    with UptimeKumaApi("http://127.0.0.1:3001") as api:
        api.setup("fixture", "fixture-password")
        api.login("fixture", "fixture-password")
        assert api.version == "${guest.services.uptime-kuma.package.version}"
        monitor = api.add_monitor(
            type=MonitorType.HTTP, name="status-fixture",
            url="http://127.0.0.1:3001/", interval=20)
        api.add_status_page("${slug}", "Homelab Status")
        page = next(p for p in api.get_status_pages() if p["slug"] == "${slug}")
        api.save_status_page(
            "${slug}", id=page["id"], title="Homelab Status", published=True,
            theme="dark", publicGroupList=[{
                "name": "Homelab", "weight": 1,
                "monitorList": [{"id": monitor["monitorID"]}],
            }])
        # Match production: the SSO-protected admin backend has no local auth.
        settings = api.get_settings()
        settings["disableAuth"] = True
        api._call("setSettings", (settings, "fixture-password"))
  '';
in
assert guest.services.uptime-kuma.package.version == "2.5.13";
assert host.services.uptime-kuma-sync.statusPage.enable;
assert lib.hasInfix "status.helianthus.jetzt" (builtins.readFile ../hosts/gelbetasse/status.caddy);
pkgs.testers.runNixOSTest {
  name = "uptime-kuma-status";
  # 300s was too small on slow builders under parallel check load:
  # the guest was still booting (systemd-logind not up) when the
  # driver SIGTERM'd it (exit 143), although nothing had failed.
  globalTimeout = 900;
  nodes.machine = {
    virtualisation.memorySize = 2048;
    environment.systemPackages = [ pkgs.curl ];
    networking.interfaces.lo.ipv4.addresses = [
      {
        address = "10.8.0.9";
        prefixLength = 32;
      }
    ];
    services.uptime-kuma = {
      enable = true;
      inherit (guest.services.uptime-kuma) package settings;
    };
    services.caddy = {
      enable = true;
      virtualHosts."http://status.helianthus.jetzt" =
        host.services.caddy.virtualHosts."http://status.helianthus.jetzt";
    };
  };
  testScript = ''
    import json
    import re
    import shlex

    machine.start()
    machine.wait_for_unit("uptime-kuma.service")
    machine.wait_for_unit("caddy.service")
    machine.wait_for_open_port(3001)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:3001/ >/dev/null")
    machine.succeed("${apiPython}/bin/python3 ${setup}")
    curl = "curl --path-as-is --max-time 10 -sS -H 'Host: status.helianthus.jetzt' "

    def request(path, options="--fail"):
        return machine.succeed(curl + options + " " + shlex.quote("http://127.0.0.1" + path))

    with subtest("public root stays on the public domain"):
        headers = request("/", "-I").lower()
        assert "302" in headers and "location: /status/${slug}" in headers, headers
        assert ".home.arpa" not in headers

    with subtest("page assets and read-only APIs work with the updated server"):
        html = request("/status/${slug}")
        assets = re.findall(r'(?:src|href)="(/(?:assets/[^"]+|icon.svg))"', html)
        assert assets, html
        for path in assets:
            request(path, "--fail -o /dev/null")
        page = json.loads(request("/api/status-page/${slug}"))
        assert page["config"]["published"] and page["config"]["theme"] == "dark"
        assert page["publicGroupList"][0]["monitorList"][0]["name"] == "status-fixture"
        beats = json.loads(request("/api/status-page/heartbeat/${slug}"))
        assert "heartbeatList" in beats and "uptimeList" in beats
        manifest = json.loads(request("/api/status-page/${slug}/manifest.json"))
        assert manifest["start_url"] == "/status/${slug}"
        request("/status/${slug}", "--fail -I")

    with subtest("admin, sockets, other pages and writes are never public"):
        for path in [
            "/dashboard", "/manage-status-page", "/add", "/settings", "/setup",
            "/socket.io/?EIO=4&transport=polling", "/api/entry-page", "/metrics",
            "/status/other", "/api/status-page/other",
            "/api/status-page/heartbeat/other", "/api/badge/1/status",
            "/assets/../dashboard", "/assets/%2e%2e/dashboard",
        ]:
            assert request(path, "-o /dev/null -w '%{http_code}'") == "404", path
        for method in ["POST", "PUT", "PATCH", "DELETE", "OPTIONS"]:
            for path in ["/api/status-page/${slug}", "/status/${slug}", "/assets/test.js"]:
                assert request(path, f"-X {method} -o /dev/null -w '%{{http_code}}'") == "404", (method, path)
  '';
}
