{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.musicbox.config.config;
  certs = import ../lib/certs.nix;
  web = import ../data/network/sso-web.nix;
  # The fixture auth server must sit on the port the production music
  # vhost forward-auths to (ldap-guard on mireo, 9099).
  authPort =
    let
      raw =
        builtins.match ".*forward_auth ([^ ]+):([0-9]+).*"
          host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
      m =
        if raw == null then
          throw "musicbox test: no forward_auth host:port in production music vhost"
        else
          raw;
    in
    builtins.elemAt m 1;
  proxy = name: {
    extraConfig =
      lib.replaceStrings
        [
          "tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}"
          web.gateway.${name}.upstream
          (lib.removePrefix "http://" web.gateway.${name}.upstream)
        ]
        [
          "tls internal"
          "http://127.0.0.1:8095"
          "127.0.0.1:8095"
        ]
        host.services.caddy.virtualHosts."https://${name}".extraConfig;
  };
  authFixture = pkgs.writeText "musicbox-auth-fixture.py" ''
    import base64
    from http.server import BaseHTTPRequestHandler, HTTPServer

    EXPECTED = "Basic " + base64.b64encode(b"lucy:fixture").decode()

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            authenticated = self.headers.get("Authorization") == EXPECTED
            self.send_response(200 if authenticated else 401)
            if authenticated:
                self.send_header("Remote-User", "lucy")
            else:
                self.send_header("WWW-Authenticate", 'Basic realm="homelab-ldap", charset="UTF-8"')
            self.end_headers()
            self.wfile.write(b"LDAP login required")

    HTTPServer(("127.0.0.1", ${authPort}), Handler).serve_forever()
  '';
  createTone = pkgs.writeText "musicbox-create-tone.py" ''
    import struct
    import wave
    from pathlib import Path
    for filename, duration, title in (
        ('tone.wav', 20, b'Test tone'),
        ('short.wav', 3, b'Test tone'),
        ('autoplay.wav', 20, b'Autoplay tone'),
    ):
        # Not /run/musicbox: the player's RuntimeDirectory is wiped on every
        # player restart, and the queue-restore subtests restart/reboot.
        path = Path('/var/lib/mb-media') / filename
        with wave.open(str(path), 'wb') as tone:
            tone.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
            tone.writeframes(b'\0\0' * 8000 * duration)
        name = title + b'\0'
        info = b'INFOINAM' + struct.pack('<I', len(name)) + name + b'\0' * (len(name) % 2)
        data = path.read_bytes()
        data = data[:36] + b'LIST' + struct.pack('<I', len(info)) + info + data[36:]
        path.write_bytes(b'RIFF' + struct.pack('<I', len(data) - 8) + data[8:])
  '';
  fakeYtdlp = pkgs.writeShellScriptBin "yt-dlp" ''
    file="tone.wav"
    for arg in "$@"; do
      case "$arg" in
        "ytsearch10:Test tone")
          printf '%s\n' '{"entries":[{"url":"https://youtu.be/manual","title":"Same track as a short link"},{"url":"https://youtu.be/autoplay","title":"Autoplay tone"}]}'
          exit 0
          ;;
        ytsearch10:*)
          printf '%s\n' '{"entries":[{"url":"https://www.youtube.com/watch?v=test","title":"YouTube search result","uploader":"Test artist","duration":120,"thumbnails":[{"url":"https://i.ytimg.com/vi/test/hqdefault.jpg"}]}]}'
          exit 0
          ;;
        scsearch10:*)
          printf '%s\n' '{"entries":[{"url":"https://soundcloud.com/artist/track","title":"SoundCloud search result","uploader":"Test artist","thumbnail":"https://i1.sndcdn.com/artworks-test-large.jpg"}]}'
          exit 0
          ;;
        "https://www.youtube.com/watch?v=autoplay")
          file="autoplay.wav"
          ;;
        "https://youtu.be/short"|"https://www.youtube.com/watch?v=manual")
          file="short.wav"
          ;;
      esac
    done
    touch /run/musicbox/extractor-called
    printf '{"id":"test","title":"Test tone","url":"http://127.0.0.1:8123/%s","ext":"wav","protocol":"http"}\n' "$file"
  '';
in
pkgs.testers.runNixOSTest {
  name = "musicbox";
  nodes.machine = { lib, ... }: {
    imports = [ (import ../hosts/mireo/musicbox-service.nix { audioArgs = [ "--ao=null" ]; }) ];
    virtualisation.memorySize = guest.microvm.mem;
    environment.systemPackages = [ pkgs.curl ];
    networking.firewall.allowedTCPPorts = [
      80
      443
    ];
    networking.interfaces.lo = {
      ipv4.addresses = [
        {
          address = "10.8.0.100";
          prefixLength = 32;
        }
      ];
      ipv6.addresses = [
        {
          address = "fd00:cafe:1::100";
          prefixLength = 128;
        }
      ];
    };
    networking.hosts."127.0.0.1" = [
      "music.home.arpa"
      "wiki.home.arpa"
    ];
    services.caddy = {
      enable = true;
      globalConfig = "auto_https disable_redirects";
      virtualHosts = {
        "http://music.home.arpa" = host.services.caddy.virtualHosts."http://music.home.arpa";
        "https://music.home.arpa" = proxy "music.home.arpa";
      };
    };
    systemd.services.test-auth = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${authFixture}";
    };
    systemd.services.musicbox-player.path = lib.mkBefore [ fakeYtdlp ];
    systemd.services.musicbox-web.path = lib.mkBefore [ fakeYtdlp ];
    # The QEMU tablet stands in for the Behringer. Reuse the production
    # trigger, targeting the tablet's IDs to exercise stale USB permissions.
    services.udev.extraRules = ''
      SUBSYSTEM=="usb", ATTR{idVendor}=="0627", ATTR{idProduct}=="0001", GROUP="kvm", MODE="0660"
    '';
    systemd.services.musicbox-usb-permissions.serviceConfig =
      host.systemd.services.musicbox-usb-permissions.serviceConfig
      // {
        ExecStart =
          lib.replaceStrings [ "08bb" "2902" ] [ "0627" "0001" ]
            host.systemd.services.musicbox-usb-permissions.serviceConfig.ExecStart;
      };
    systemd.services.test-media = {
      wantedBy = [ "multi-user.target" ];
      after = [ "musicbox-player.service" ];
      serviceConfig = {
        User = "musicbox";
        ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8123 --bind 127.0.0.1 --directory /var/lib/mb-media";
      };
    };
  };
  nodes.outsider = {
    virtualisation.memorySize = 512;
    environment.systemPackages = [ pkgs.curl ];
  };
  testScript = ''
    import json

    def control(action, **kwargs):
        data = json.dumps({"action": action, **kwargs})
        machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d " + repr(data) + " http://127.0.0.1:8095/api/control")

    def status():
        return json.loads(machine.succeed("curl -fsS http://127.0.0.1:8095/api/status"))

    machine.start(allow_reboot=True)  # the queue-restore subtest reboots the guest
    machine.wait_for_unit("musicbox-player.service")
    machine.wait_for_unit("musicbox-web.service")
    machine.wait_for_unit("caddy.service")
    machine.wait_for_unit("test-auth.service")
    machine.wait_for_open_port(8095)
    machine.wait_for_open_port(8123)
    machine.wait_for_open_port(443)
    machine.wait_for_open_port(${authPort})
    with subtest("LAN and loopback can use the Musicbox without login"):
        machine.succeed("curl --noproxy '*' -sSI http://music.home.arpa/ | grep -F 'Location: https://music.home.arpa/'")
        for address, connect in [
            ("127.0.0.1", "127.0.0.1"), ("10.8.0.100", "127.0.0.1"),
            ("::1", "[::1]"), ("fd00:cafe:1::100", "[::1]"),
        ]:
            curl = f"curl --noproxy '*' -kfSs --interface {address} --connect-to music.home.arpa:443:{connect}:443"
            machine.succeed(curl + " https://music.home.arpa/ | grep 'Musik suchen'")
            machine.succeed(curl + " https://music.home.arpa/live | grep 'Musicbox Live'")
            result = json.loads(machine.succeed(curl + " 'https://music.home.arpa/api/search?source=youtube&q=test'"))
            assert result["items"][0]["title"] == "YouTube search result", result
            state = json.loads(machine.succeed(curl + " https://music.home.arpa/api/status"))
            assert state["user"] is None and not state["permissions"]["control"], state
            machine.succeed(curl.replace("-kfSs", "-ksS") + " -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"volume\",\"value\":50}' -o /dev/null -w '%{http_code}' https://music.home.arpa/api/control | grep -Fx 403")
            machine.succeed(curl.replace("-kfSs", "-ksS") + " -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"eq\",\"value\":{\"enabled\":true,\"hpf\":{\"enabled\":false,\"freq\":20},\"bands\":[{\"freq\":70,\"gain\":4,\"q\":1.2},{\"freq\":250,\"gain\":0,\"q\":1.2},{\"freq\":3000,\"gain\":0,\"q\":1.2},{\"freq\":10000,\"gain\":0,\"q\":1.2}]}}' -o /dev/null -w '%{http_code}' https://music.home.arpa/api/control | grep -Fx 403")
            authenticated = curl + " -u lucy:fixture"
            state = json.loads(machine.succeed(authenticated + " https://music.home.arpa/api/status"))
            assert state["user"] == "lucy" and state["permissions"]["control"], state
            machine.succeed(authenticated + " -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"volume\",\"value\":50}' https://music.home.arpa/api/control")
        for headers in [
            "-H 'Remote-User: lucy' -H 'Remote-Groups: admins'",
            "-u lucy:wrong -H 'Remote-User: lucy'",
            "-u lucy:wrong",
        ]:
            state = json.loads(machine.succeed("curl --noproxy '*' -kfSs " + headers + " https://music.home.arpa/api/status"))
            assert state["user"] is None and not state["permissions"]["control"], state
            machine.succeed("curl --noproxy '*' -ksS " + headers + " -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"next\"}' -o /dev/null -w '%{http_code}' https://music.home.arpa/api/control | grep -Fx 403")
        machine.succeed("curl --noproxy '*' -ksS -X POST -H 'Content-Type: application/json' -d '{\"action\":\"stop\"}' -o /dev/null -w '%{http_code}' https://music.home.arpa/api/control | grep -Fx 403")
        # /ldap-login triggers the Basic challenge; with valid creds it
        # redirects back to the referring page (/live when coming from
        # there, else home; browser then sends creds preemptively).
        machine.succeed("curl --noproxy '*' -ksS -o /dev/null -D - https://music.home.arpa/ldap-login | grep -iF 'www-authenticate: Basic realm=\"homelab-ldap\"'")
        machine.succeed("curl --noproxy '*' -ksS -u lucy:fixture -o /dev/null -w '%{http_code}' https://music.home.arpa/ldap-login | grep -Fx 302")
        machine.succeed("curl --noproxy '*' -ksS -u lucy:fixture -H 'Referer: https://music.home.arpa/live' -o /dev/null -D - https://music.home.arpa/ldap-login | grep -i '^location: /live'")
        # Browsers send no Referer here (musicbox serves
        # Referrer-Policy: no-referrer), so the Live UI carries the
        # target as ?next=/live instead.
        machine.succeed("curl --noproxy '*' -ksS -u lucy:fixture -o /dev/null -D - 'https://music.home.arpa/ldap-login?next=/live' | grep -i '^location: /live'")
        # Legacy /sso/ links (stale clients) redirect to the LDAP login.
        machine.succeed("curl --noproxy '*' -ksS -o /dev/null -D - https://music.home.arpa/sso/ | grep -i '^location: /ldap-login'")
    with subtest("non-LAN clients cannot bypass LDAP login using forwarded headers"):
        outsider.start()
        outsider.wait_for_unit("multi-user.target")
        for headers in [
            "",
            "-H 'X-Forwarded-For: 10.8.0.100' -H 'X-Real-IP: 10.8.0.100' -H 'Forwarded: for=10.8.0.100' -H 'Remote-User: lucy'",
            "-H 'X-Forwarded-For: fd00:cafe:1::100'",
        ]:
            for path, options in [
                ("/", ""), ("/live", ""), ("/api/status", ""), ("/api/search?source=youtube&q=test", ""),
                ("/api/control", "-X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"stop\"}'"),
            ]:
                outsider.succeed(
                    "curl --noproxy '*' -ksS --connect-to music.home.arpa:443:machine:443 "
                    + headers + " " + options + " -o /dev/null -w '%{http_code}' 'https://music.home.arpa"
                    + path + "' | grep -Fx 401"
                )
        outsider.fail("curl --noproxy '*' -fsS --connect-timeout 3 http://machine:8095/api/status")
        state = json.loads(outsider.succeed("curl --noproxy '*' -kfSs --connect-to music.home.arpa:443:machine:443 -u lucy:fixture https://music.home.arpa/api/status"))
        assert state["user"] == "lucy" and state["permissions"]["control"], state
    with subtest("auth outages do not block LAN access or open external access"):
        machine.succeed("systemctl stop test-auth.service")
        machine.succeed("curl --noproxy '*' -kfSs https://music.home.arpa/ | grep 'Musik suchen'")
        outsider.succeed("curl --noproxy '*' -ksS --connect-to music.home.arpa:443:machine:443 -o /dev/null -w '%{http_code}' https://music.home.arpa/ | grep -Fx 502")
    node = machine.succeed("udevadm trigger --verbose --dry-run --subsystem-match=usb --attr-match=idVendor=0627 --attr-match=idProduct=0001").strip()
    assert node, "QEMU USB tablet not found"
    device = "/dev/" + machine.succeed(f"udevadm info --query=name --path={node}").strip()
    for _ in range(2):
        machine.succeed(f"chown root:root {device}")
        machine.succeed(f"chmod 0664 {device}")
        machine.succeed("systemctl start musicbox-usb-permissions.service")
        machine.succeed(f"test \"$(stat -c '%U:%G %a' {device})\" = 'root:kvm 660'")
    machine.succeed("curl --fail http://127.0.0.1:8095/ | grep Musicbox")
    machine.succeed("curl --fail http://127.0.0.1:8095/live | grep 'Musicbox Live'")
    for source, title in [("youtube", "YouTube search result"), ("soundcloud", "SoundCloud search result")]:
        result = json.loads(machine.succeed(f"curl -fsS 'http://127.0.0.1:8095/api/search?source={source}&q=test'"))
        assert result["items"][0]["title"] == title, result
        assert result["items"][0]["thumbnail"].startswith("https://"), result
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' 'http://127.0.0.1:8095/api/search?source=other&q=test') = 400")
    machine.wait_until_succeeds("test -S /run/musicbox/mpv.sock")
    machine.succeed("install -d -m 0777 /var/lib/mb-media")
    machine.succeed("runuser -u musicbox -- ${pkgs.python3}/bin/python3 ${createTone}")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"play\",\"url\":\"https://youtu.be/example\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("test -f /run/musicbox/extractor-called", timeout=120)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": false'", timeout=120)
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"pause\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"paused\": true'", timeout=120)
    machine.succeed("runuser -u musicbox -- rm /run/musicbox/extractor-called")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"play\",\"url\":\"https://soundcloud.com/artist/track\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("test -f /run/musicbox/extractor-called", timeout=120)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": false'", timeout=120)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"paused\": false'", timeout=120)
    # Runtime EQ rebuilds the @meter lavfi graph on the real player; astats
    # metadata must then be visible in status while the tone plays.
    control("eq", value={"enabled": True, "hpf": {"enabled": False, "freq": 20}, "bands": [{"freq": 70, "gain": 4, "q": 1.2}, {"freq": 250, "gain": 0, "q": 1.2}, {"freq": 3000, "gain": 0, "q": 1.2}, {"freq": 10000, "gain": 0, "q": 1.2}]})
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | ${pkgs.python3}/bin/python3 -c 'import json,sys; s=json.load(sys.stdin); assert s[\"eq\"][\"bands\"][0][\"gain\"]==4.0 and s[\"eq\"][\"enabled\"] and s[\"meter\"] is not None and len(s[\"rta\"])==31, s'", timeout=120)
    control("queue", url="https://youtu.be/second")
    control("queue", url="https://youtu.be/third")
    items = status()["items"]
    assert len(items) == 3, items
    current, second, third = [item["id"] for item in items]
    assert items[0]["current"]
    with subtest("guests can append tracks, but cannot interrupt playback"):
        guest_control = "curl --noproxy '*' -kfSs -H 'Content-Type: application/json' -H 'X-Musicbox: 1'"
        machine.succeed(guest_control + " -d '{\"action\":\"queue\",\"url\":\"https://youtu.be/guest\"}' https://music.home.arpa/api/control")
        queued = status()["items"]
        assert len(queued) == 4 and queued[0]["id"] == current and queued[0]["current"], queued
        control("remove-item", id=queued[-1]["id"])
    control("move-down", id=second)
    assert [item["id"] for item in status()["items"]] == [current, third, second]
    control("move-up", id=second)
    assert [item["id"] for item in status()["items"]] == [current, second, third]
    control("remove-item", id=second)
    assert [item["id"] for item in status()["items"]] == [current, third]
    control("play-item", id=third)
    machine.wait_until_succeeds(f"curl -fsS http://127.0.0.1:8095/api/status | ${pkgs.python3}/bin/python3 -c 'import json,sys; assert any(x[\"id\"] == {third} and x[\"current\"] for x in json.load(sys.stdin)[\"items\"])'", timeout=120)
    assert next(item["id"] for item in status()["items"] if item["current"]) == third
    control("queue", url="https://soundcloud.com/artist/another")
    control("clear-queue")
    assert [item["id"] for item in status()["items"]] == [current, third]
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"volume\",\"value\":42}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"volume\": 42'", timeout=120)
    with subtest("LDAP logins can pause and skip through the production proxy"):
        machine.succeed("systemctl start test-auth.service")
        machine.wait_for_open_port(${authPort})
        authenticated = "curl --noproxy '*' -kfSs -u lucy:fixture -H 'Content-Type: application/json' -H 'X-Musicbox: 1'"
        machine.succeed(authenticated + " -d '{\"action\":\"pause\"}' https://music.home.arpa/api/control")
        assert status()["paused"]
        machine.succeed(authenticated + " -d '{\"action\":\"pause\"}' https://music.home.arpa/api/control")
        assert not status()["paused"]
        control("queue", url="https://youtu.be/skip-target")
        target = status()["items"][-1]["id"]
        machine.succeed(authenticated + " -d '{\"action\":\"next\"}' https://music.home.arpa/api/control")
        assert next(item["id"] for item in status()["items"] if item["current"]) == target
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{\"action\":\"stop\"}' http://127.0.0.1:8095/api/control) = 403")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"play\",\"url\":\"https://127.0.0.1/\"}' http://127.0.0.1:8095/api/control) = 400")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"eq\",\"value\":{\"enabled\":true,\"hpf\":{\"enabled\":false,\"freq\":20},\"bands\":[{\"freq\":70,\"gain\":true,\"q\":1.2},{\"freq\":250,\"gain\":0,\"q\":1.2},{\"freq\":3000,\"gain\":0,\"q\":1.2},{\"freq\":10000,\"gain\":0,\"q\":1.2}]}}' http://127.0.0.1:8095/api/control) = 400")
    machine.succeed("curl -fsS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -H 'Remote-User: lucy' -d '{\"action\":\"stop\"}' http://127.0.0.1:8095/api/control")
    machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"idle\": true'", timeout=120)
    with subtest("Autoplay continues at natural EOF and gives queued tracks priority"):
        assert not status()["autoplay"]
        control("autoplay", value=True)
        control("play", url="https://youtu.be/short")
        control("queue", url="https://www.youtube.com/watch?v=manual")
        queued_id = status()["items"][-1]["id"]
        wait_status = "curl -fsS http://127.0.0.1:8095/api/status | "
        machine.wait_until_succeeds(wait_status + f"${pkgs.python3}/bin/python3 -c 'import json,sys; s=json.load(sys.stdin); assert any(x[\"current\"] and x[\"id\"] == {queued_id} for x in s[\"items\"])'", timeout=120)
        machine.wait_until_succeeds(wait_status + "grep '\"title\": \"Autoplay tone\"'", timeout=120)
        assert status()["items"][1]["played"]
        control("stop")
        state = status()
        assert state["idle"] and state["autoplay"] and not state["autoplay_searching"], state
    with subtest("only authenticated users can restart the player"):
        machine.succeed("test $(curl --noproxy '*' -ksS -X POST -H 'Content-Type: application/json' -H 'X-Musicbox: 1' -d '{\"action\":\"restart\"}' -o /dev/null -w '%{http_code}' https://music.home.arpa/api/control) = 403")
        control("play", url="https://youtu.be/queued-one")
        control("queue", url="https://youtu.be/queued-two")
        queue_wait = "curl -fsS http://127.0.0.1:8095/api/status | " + "${pkgs.python3}/bin/python3 -c 'import json,sys; s=json.load(sys.stdin); assert len(s[\"items\"]) == 2 and s[\"items\"][0][\"current\"] and not s[\"idle\"]'"
        machine.wait_until_succeeds(queue_wait, timeout=120)
        old_pid = machine.succeed("systemctl show musicbox-player.service -p MainPID --value").strip()
        machine.succeed(authenticated + " -d '{\"action\":\"restart\"}' https://music.home.arpa/api/control")
        machine.wait_until_succeeds("test \"$(systemctl show musicbox-player.service -p MainPID --value)\" != \"" + old_pid + "\"")
        machine.wait_until_succeeds("test -S /run/musicbox/mpv.sock")
        machine.wait_until_succeeds(queue_wait, timeout=120)
        restored = status()
        assert [item["played"] for item in restored["items"]] == [False, False], restored
    with subtest("an unfinished queue survives a reboot and resumes paused"):
        control("pause")
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | grep '\"paused\": true'", timeout=120)
        machine.reboot()
        machine.wait_for_unit("musicbox-player.service")
        machine.wait_for_unit("musicbox-web.service")
        machine.wait_for_open_port(8095)
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8095/api/status | " + "${pkgs.python3}/bin/python3 -c 'import json,sys; s=json.load(sys.stdin); assert len(s[\"items\"]) == 2 and s[\"items\"][0][\"current\"] and not s[\"idle\"] and s[\"paused\"]'", timeout=90)
        assert status()["items"][0]["current"]
  '';
}
