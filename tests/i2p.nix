{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.i2p.config.config;
  cfg = guest.services.i2pd;
  unit = guest.systemd.services.i2pd;
in
assert host.microvm.vms.i2p.autostart;
assert lib.elem "microvm-virtiofsd@i2p.service" host.systemd.services.i2p-host-keys.before;
assert lib.elem "microvm-virtiofsd@i2p.service" host.systemd.services.i2p-host-keys.requiredBy;
assert lib.elem "i2p.home.arpa,i2p,10.8.0.34,fd00:cafe:1::34"
  host.services.dnsmasq.settings.host-record;
assert lib.elem "i2p.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."10.8.0.34";
assert lib.any (
  volume: volume.mountPoint == "/var/lib/i2pd" && volume.image == "i2p-data.img"
) guest.microvm.volumes;
assert cfg.enable && cfg.checkConfig && !cfg.gracefulShutdown;
assert cfg.settings.bandwidth == 256 && cfg.settings.share == 50;
assert cfg.settings.reseed.verify && !cfg.settings.upnp.enabled;
assert cfg.settings.httpproxy.outproxy == "" && !cfg.settings.socksproxy.outproxy.enabled;
assert cfg.settings.http.address == "127.0.0.1" && cfg.settings.http.strictheaders;
assert lib.all (name: !cfg.settings.${name}.enabled) [
  "sam"
  "bob"
  "i2cp"
  "i2pcontrol"
];
assert lib.attrNames cfg.serverTunnels == [ "startpage" ];
assert cfg.serverTunnels.startpage.host == "127.0.0.1";
assert cfg.serverTunnels.startpage.port == 8080 && cfg.serverTunnels.startpage.inport == 80;
assert cfg.serverTunnels.startpage.keys == "startpage-keys.dat";
assert
  cfg.serverTunnels.startpage.inbound.length == 3 && cfg.serverTunnels.startpage.outbound.length == 3;
assert !unit.serviceConfig.DynamicUser && unit.serviceConfig.StateDirectoryMode == "0700";
assert
  guest.networking.firewall.allowedTCPPorts == [
    22
    17442
  ];
assert guest.networking.firewall.allowedUDPPorts == [ 17442 ];
assert lib.all (port: !lib.elem port host.networking.firewall.allowedTCPPorts) [
  4444
  4447
  7070
  8080
  17442
];
pkgs.testers.runNixOSTest {
  name = "i2p";

  nodes = {
    router = { lib, ... }: {
      imports = [ ../hosts/mireo/i2p-service.nix ];
      # No public network needed: test startup, keys, listeners and filtering.
      services.i2pd.settings = {
        ipv4 = lib.mkForce false;
        ipv6 = lib.mkForce false;
        reseed.urls = "";
      };
      networking.interfaces.eth1 = {
        ipv4.addresses = [
          {
            address = "10.8.0.34";
            prefixLength = 24;
          }
          {
            address = "192.0.2.1";
            prefixLength = 24;
          }
        ];
        ipv6.addresses = [
          {
            address = "fd00:cafe:1::34";
            prefixLength = 64;
          }
          {
            address = "fd00:dead::1";
            prefixLength = 64;
          }
        ];
      };
      environment.systemPackages = [ pkgs.curl ];
    };
    client = {
      networking.interfaces.eth1 = {
        ipv4.addresses = [
          {
            address = "10.8.0.100";
            prefixLength = 24;
          }
          {
            address = "192.0.2.2";
            prefixLength = 24;
          }
        ];
        ipv6.addresses = [
          {
            address = "fd00:cafe:1::100";
            prefixLength = 64;
          }
          {
            address = "fd00:dead::2";
            prefixLength = 64;
          }
        ];
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.python3
      ];
    };
  };

  testScript = ''
    import json

    start_all()
    router.wait_for_unit("i2pd.service")
    router.wait_for_unit("caddy.service")
    router.wait_for_open_port(7070)
    router.wait_for_open_port(8080)
    client.wait_for_unit("multi-user.target")

    with subtest("verified reseeding has the packaged trust anchors"):
        router.succeed("test -n \"$(find ${cfg.settings.certsdir}/reseed -name '*.crt' -print -quit)\"")
        router.fail("journalctl -u i2pd --no-pager | grep -F \"Can't load reseed certificates\"")

    def connect(address, source, port):
        # A TCP probe, not an I2P request: this stays entirely offline.
        script = (
            "import socket; "
            f"s=socket.socket(socket.AF_INET6 if ':' in {address!r} else socket.AF_INET); "
            "s.settimeout(2); "
            f"s.bind(({source!r}, 0)); s.connect(({address!r}, {port})); s.close()"
        )
        return "python3 -c " + json.dumps(script)

    with subtest("LAN proxies accept IPv4 and IPv6"):
        for address, source in [("10.8.0.34", "10.8.0.100"), ("fd00:cafe:1::34", "fd00:cafe:1::100")]:
            for port in [4444, 4447]:
                client.wait_until_succeeds(connect(address, source, port), timeout=30)

    with subtest("non-LAN clients cannot use either proxy"):
        for address, source in [("192.0.2.1", "192.0.2.2"), ("fd00:dead::1", "fd00:dead::2")]:
            for port in [4444, 4447]:
                client.fail(connect(address, source, port))

    with subtest("console and website backend have no LAN listeners"):
        for address, source in [("10.8.0.34", "10.8.0.100"), ("fd00:cafe:1::34", "fd00:cafe:1::100")]:
            for port in [7070, 8080]:
                client.fail(connect(address, source, port))
        router.succeed("curl --fail -sS -H 'Host: localhost' http://127.0.0.1:7070/ >/dev/null")

    with subtest("only the static page is served; no internal routes or external resources"):
        headers = router.succeed("curl --fail -sS -D - -H 'Host: localhost' http://127.0.0.1:8080/")
        assert "Willkommen im I2P" in headers
        assert "default-src 'none'" in headers
        assert "no-referrer" in headers
        assert "home.arpa" not in headers and "<script" not in headers
        for path in ["/admin", "/_matrix/client", "/startpage-keys.dat"]:
            code = router.succeed(
                f"curl -sS -o /dev/null -w '%{{http_code}}' http://127.0.0.1:8080{path}"
            )
            assert code == "404", (path, code)

    with subtest("router and eepsite identities survive a restart and reboot"):
        paths = ["/var/lib/i2pd/router.keys", "/var/lib/i2pd/startpage-keys.dat"]
        for path in paths:
            router.wait_until_succeeds(f"test -s {path}")
        def hashes():
            return router.succeed("sha256sum " + " ".join(paths))
        original = hashes()
        router.succeed("test $(stat -c %a /var/lib/i2pd) = 700")
        router.succeed("systemctl restart i2pd")
        router.wait_for_open_port(7070)
        assert hashes() == original
        router.shutdown()
        router.start()
        router.wait_for_unit("i2pd.service")
        router.wait_for_open_port(7070)
        assert hashes() == original
  '';
}
