{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "lan-vpn";
  nodes.router = {
    imports = [ ../hosts/mireo/lan-vpn.nix ];
    system.stateVersion = "26.05";
    networking = {
      useNetworkd = true;
      nftables.enable = true;
      firewall.trustedInterfaces = [ "br0" ];
      nat = {
        enable = true;
        externalInterface = "wan";
        internalInterfaces = [ "br0" ];
      };
    };
    boot.kernelModules = [ "br_netfilter" ];
    boot.kernel.sysctl = {
      "net.bridge.bridge-nf-call-iptables" = 1;
      "net.bridge.bridge-nf-call-ip6tables" = 1;
      "net.ipv6.conf.all.forwarding" = 1;
      "net.ipv6.conf.default.forwarding" = 1;
    };
    systemd.network.netdevs."30-br0".netdevConfig = {
      Name = "br0";
      Kind = "bridge";
    };
    systemd.network.networks."30-br0" = {
      matchConfig.Name = "br0";
      networkConfig.ConfigureWithoutCarrier = true;
      networkConfig.IPv6Forwarding = true;
      address = [
        "10.8.0.1/24"
        "fd00:cafe:1::1/64"
      ];
    };
    services.caddy.group = "root";
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        interface = "br0";
        bind-dynamic = true;
        no-resolv = true;
        local = "/home.arpa/";
        host-record = "vpn.home.arpa,10.8.0.1,fd00:cafe:1::1";
        address = "/check.example/192.0.2.1";
      };
    };
    environment.systemPackages = [
      pkgs.curl
      pkgs.dig
      pkgs.dnsmasq
      pkgs.python3
    ];
    # Dynamic country tunnels: wg-quick is stubbed — the "wg-lan-*"
    # interfaces are pre-created veth ends in the test namespaces, the
    # stub just link-ups/downs them (dir name mullvad-lan-<id> maps to
    # iface wg-lan-<id>).
    environment.etc."lan-vpn-test/wg-quick-stub" = {
      mode = "0755";
      text = ''
        #!/bin/sh
        d=$(basename "$(dirname "$2")")
        iface="wg-$${d#mullvad-}"
        if [ "$1" = up ]; then
          ip link set "$iface" up 2>/dev/null || true
        else
          ip link set "$iface" down 2>/dev/null || true
        fi
        exit 0
      '';
    };
    systemd.services.lan-vpn.environment.LAN_VPN_WG_QUICK =
      pkgs.lib.mkForce "/etc/lan-vpn-test/wg-quick-stub";
  };

  testScript = ''
    router.wait_for_unit("lan-vpn-rules.service")
    router.wait_for_unit("lan-vpn.socket")
    router.wait_for_unit("lan-vpn-dns.service")
    router.wait_for_unit("lan-vpn-dns-adguard.service")
    router.wait_for_unit("lan-vpn-dns-strict.service")
    router.wait_for_unit("dnsmasq.service")
    router.wait_until_succeeds("ip -4 rule show | grep 10808")

    def namespace(name, link, mac=None):
        mac_option = f"address {mac}" if mac else ""
        router.succeed(
            f"ip netns add {name}; ip link add {link} type veth peer name eth0 netns {name}",
            f"ip link set {link} up; ip -n {name} link set lo up",
            f"ip -n {name} link set eth0 {mac_option} up",
        )

    for i, name in enumerate(("selected", "ordinary", "c4", "c5", "c6"), 2):
        namespace(name, f"lan{i}", f"02:00:00:00:00:0{i}")
        router.succeed(
            f"ip link set lan{i} master br0",
            f"ip -n {name} addr add 10.8.0.{i}/24 dev eth0",
            f"ip -n {name} -6 addr add fd00:cafe:1::{i}/64 dev eth0 nodad",
            f"ip -n {name} route add default via 10.8.0.1",
            f"ip -n {name} -6 route add default via fd00:cafe:1::1",
        )

    for name, link, net in (
        ("vpn", "wg-lan", 1),
        ("direct", "wan", 2),
        ("vpnde", "wg-lan-de-fra", 3),
        ("vpnch", "wg-lan-ch-zrh", 4),
        ("vpnfr", "wg-lan-fr-par", 5),
        ("vpns", "wg-lan-se-sto", 6),
    ):
        namespace(name, link)
        router.succeed(
            f"ip addr add 172.16.{net}.1/24 dev {link}",
            f"ip -n {name} addr add 172.16.{net}.2/24 dev eth0",
            f"ip -n {name} addr add 203.0.113.1/32 dev lo",
            f"mkdir -p /tmp/{name}; echo {name} > /tmp/{name}/index.html",
        )
        router.execute(
            f"ip netns exec {name} python3 -m http.server 8080 --bind 203.0.113.1 "
            f"--directory /tmp/{name} >/tmp/{name}.log 2>&1 &"
        )
    router.succeed(
        "ip route replace default via 172.16.2.2 dev wan",
        "ip route add default via 172.16.1.2 dev wg-lan table 808",
        # Dynamic-country routes are added by lan-vpn.py itself
        # (ip route replace in the exit's table when wg-quick runs).
        "ip addr add 2001:db8:200::1/64 dev wan nodad",
        "ip -n direct addr add 2001:db8:200::2/64 dev eth0 nodad",
        "ip -n direct -6 route add fd00:cafe:1::/64 via 2001:db8:200::1",
        "ip -n vpn addr add 10.64.0.1/32 dev lo",
        "ip netns exec vpn dnsmasq --conf-file=/dev/null --bind-interfaces "
        "--listen-address=10.64.0.1 --no-resolv --address=/check.example/192.0.2.2",
        "ip -n ordinary addr add 10.8.0.30/32 dev lo",
        "ip netns exec ordinary dnsmasq --conf-file=/dev/null --bind-interfaces "
        "--listen-address=10.8.0.3,10.8.0.30,fd00:cafe:1::3 --no-resolv --address=/check.example/192.0.2.3",
    )
    router.wait_until_succeeds("curl --unix-socket /run/lan-vpn.sock -fsS http://localhost/ | grep Mullvad")

    # Fake provisioned configs for the dynamic countries used below
    # (in prod, mullvad-wg.nix provisioners create these at boot).
    for cid in ("de-fra", "ch-zrh", "fr-par", "se-sto"):
        router.succeed(
            f"mkdir -p /var/lib/mullvad-lan-{cid}",
            f"echo stub > /var/lib/mullvad-lan-{cid}/wg.conf",
        )

    def curl(device):
        return f"ip netns exec {device} curl --max-time 3 -fsS http://203.0.113.1:8080/"

    def dns(address, extra=""):
        return f"ip netns exec selected dig +time=2 +tries=1 +short @{address} {extra}"

    toggle = (
        "curl --unix-socket /run/lan-vpn.sock -fsS -o /dev/null -w '%{http_code}' "
        "--data mac=02:00:00:00:00:02 --data mode="
    )
    origin = " -H 'Origin: https://vpn.home.arpa' http://localhost/"
    v6 = "ping -6 -c1 -W2 2001:db8:200::2"

    with subtest("direct is the default and a foreign Origin cannot switch it"):
        router.wait_until_succeeds(curl("selected") + " | grep '^direct$'")
        router.fail(toggle + "on http://localhost/")
        router.succeed("ip netns exec selected " + v6)
        router.succeed(dns("10.8.0.3", "check.example") + " | grep '^192.0.2.3$'")

    with subtest("VPN selection affects only one MAC on both IP families"):
        assert router.succeed(toggle + "on" + origin) == "303"
        router.succeed(curl("selected") + " | grep '^vpn$'")
        router.succeed(curl("ordinary") + " | grep '^direct$'")
        router.fail("ip netns exec selected " + v6)
        router.succeed("ip netns exec ordinary " + v6)
        router.succeed("ip netns exec selected ping -6 -c1 -W2 fd00:cafe:1::3")

    with subtest("DNS goes through the VPN even with an explicit same-bridge resolver"):
        for address, proto in (("10.8.0.1", ""), ("10.8.0.3", ""), ("fd00:cafe:1::3", "+tcp")):
            router.succeed(dns(address, f"{proto} check.example") + " | grep '^192.0.2.2$'")
        router.succeed(dns("10.8.0.1", "vpn.home.arpa") + " | grep '^10.8.0.1$'")

    def post(mac, mode, extra="", headers=""):
        return router.succeed(
            "curl --unix-socket /run/lan-vpn.sock -fsS -o /dev/null -w '%{http_code}' "
            f"--data mac={mac} --data mode={mode} {extra} "
            f"-H 'Origin: https://vpn.home.arpa' {headers} http://localhost/"
        )

    with subtest("api exposes exits, blockers and per-exit tunnels"):
        api = router.succeed("curl --unix-socket /run/lan-vpn.sock -fsS http://localhost/api/state")
        assert '"id": "de-fra"' in api and '"id": "adguard"' in api and '"iface": "wg-lan-de-fra"' in api, api
        assert '"id": "ch-zrh"' in api and '"exitsTotal": 92' in api, api

    with subtest("dynamic exit country de-fra routes via its own on-demand tunnel, blocker stays independent"):
        assert post("02:00:00:00:00:02", "on", "--data exit=de-fra --data blocker=none") == "303"
        router.succeed(curl("selected") + " | grep '^vpnde$'")
        router.succeed(curl("ordinary") + " | grep '^direct$'")
        assert post("02:00:00:00:00:02", "on", "--data exit=de-fra --data blocker=adguard") == "303"
        router.succeed(curl("selected") + " | grep '^vpnde$'")
        router.succeed(dns("10.8.0.1", "check.example") + " | grep '^192.0.2.3$'")

    with subtest("blocker profiles pick different DNS paths"):
        assert post("02:00:00:00:00:02", "on", "--data exit=nl --data blocker=adguard") == "303"
        router.succeed(curl("selected") + " | grep '^vpn$'")
        router.succeed(dns("10.8.0.1", "check.example") + " | grep '^192.0.2.3$'")
        assert post("02:00:00:00:00:02", "on", "--data blocker=strict") == "303"
        router.succeed(dns("10.8.0.1", "www.googletagmanager.com") + " | grep '^0.0.0.0$'")
        router.succeed(dns("10.8.0.1", "check.example") + " | grep '^192.0.2.3$'")
        assert post("02:00:00:00:00:02", "on", "--data blocker=none") == "303"
        router.succeed(dns("10.8.0.1", "check.example") + " | grep '^192.0.2.2$'")

    with subtest("non-admin users only see and steer their own device"):
        # Selected device (10.8.0.2) has talked by now, so the neighbor
        # table resolves its client IP (like Caddy's X-Forwarded-For) to its MAC.
        own = "-H 'Remote-User: natasha' -H 'Remote-Groups: users' -H 'X-Forwarded-For: 10.8.0.2'"
        neigh = router.succeed("ip neigh show dev br0")
        api = router.succeed(f"curl --unix-socket /run/lan-vpn.sock -fsS {own} http://localhost/api/state")
        assert "10.8.0.2 lladdr 02:00:00:00:00:02" in neigh, neigh
        assert '"ownMacs": ["02:00:00:00:00:02"]' in api, api[:3000]
        page = router.succeed(f"curl --unix-socket /run/lan-vpn.sock -fsS {own} http://localhost/")
        assert "02:00:00:00:00:02" in page and "02:00:00:00:00:03" not in page, (
            "02" in page, page[page.find("state-data"):page.find("state-data") + 3000]
        )
        assert post("02:00:00:00:00:02", "off", headers=own) == "303"
        router.succeed(curl("selected") + " | grep '^direct$'")
        status, out = router.execute(
            "curl --unix-socket /run/lan-vpn.sock -fsS -o /dev/null -w '%{http_code}' "
            "--data mac=02:00:00:00:00:03 --data mode=on "
            f"-H 'Origin: https://vpn.home.arpa' {own} http://localhost/"
        )
        assert status != 0 and "403" in out, (status, out)
        router.succeed(curl("ordinary") + " | grep '^direct$'")
        # Owner switches their own device back on.
        assert post("02:00:00:00:00:02", "on", "--data exit=nl --data blocker=none", headers=own) == "303"
        router.succeed(curl("selected") + " | grep '^vpn$'")

    with subtest("five clients use five different countries at the same time"):
        m = {i: f"02:00:00:00:00:0{i}" for i in (2, 3, 4, 5, 6)}
        plan = [
            ("selected", m[2], "nl", "vpn"),
            ("c4", m[4], "de-fra", "vpnde"),
            ("c5", m[5], "ch-zrh", "vpnch"),
            ("c6", m[6], "fr-par", "vpnfr"),
            ("ordinary", m[3], "se-sto", "vpns"),
        ]
        for device, mac, exit_id, expect in plan:
            assert post(mac, "on", f"--data exit={exit_id} --data blocker=none") == "303"
            router.wait_until_succeeds(curl(device) + f" | grep '^{expect}$'")
        # All five still egress via their own country simultaneously.
        for device, mac, exit_id, expect in plan:
            router.succeed(curl(device) + f" | grep '^{expect}$'")
        # Switching one client off goes direct again, others unchanged.
        assert post(m[5], "off") == "303"
        router.succeed(curl("c5") + " | grep '^direct$'")
        router.succeed(curl("c4") + " | grep '^vpnde$'")
        # Cleanup: back to the pre-subtest state (only "selected" on NL).
        for mac in (m[3], m[4], m[6]):
            assert post(mac, "off") == "303"
        router.succeed(curl("ordinary") + " | grep '^direct$'")
        router.succeed(curl("c4") + " | grep '^direct$'")
        router.succeed(curl("c6") + " | grep '^direct$'")

    with subtest("persisted settings reload and a missing route does not fall back"):
        router.succeed("systemctl reload nftables lan-vpn-rules")
        router.succeed(curl("selected") + " | grep '^vpn$'")
        router.succeed("ip route del default table 808")
        router.fail(curl("selected"))
        router.fail(dns("10.8.0.1", "check.example") + " | grep '^192.0.2.1$'")
        router.succeed(curl("ordinary") + " | grep '^direct$'")
        assert router.succeed(toggle + "off" + origin) == "303"
        router.succeed(curl("selected") + " | grep '^direct$'")
        router.succeed("ip netns exec selected " + v6)
  '';
}
