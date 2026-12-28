{
  pkgs,
  lib,
  self,
}:
let
  mireo = self.nixosConfigurations.mireo.config;
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;
  enabled = nixosEval [
    ../modules/nixos/netwatch.nix
    {
      services.netwatch = {
        enable = true;
        knownHosts.grafana = "10.8.0.2";
      };
    }
  ];
  disabled = nixosEval [ ../modules/nixos/netwatch.nix ];
  unit = enabled.systemd.services.netwatch;
  caddyVhost = mireo.services.caddy.virtualHosts."https://netwatch.home.arpa".extraConfig or "";
  dnsHosts = mireo.microvm.vms.dns.config.config.networking.hosts."10.8.0.1" or [ ];
in
# netwatch must stay loopback-only behind Caddy+ldap-guard (a live LAN
# map with MACs is sensitive), render its static inventory from
# vm-ips.nix, and actually run its merge logic (selftest + HTTP smoke).
assert lib.assertMsg (
  !disabled.services.netwatch.enable && !(disabled.systemd.services ? netwatch)
) "netwatch: must be disabled by default with no unit";
assert lib.assertMsg (
  unit.serviceConfig.DynamicUser == true
  && lib.elem "CAP_NET_RAW" unit.serviceConfig.AmbientCapabilities
  && lib.hasInfix "netwatch.py" unit.serviceConfig.ExecStart
  && lib.hasInfix "--known-hosts" unit.serviceConfig.ExecStart
  && lib.hasInfix "--listen 127.0.0.1" unit.serviceConfig.ExecStart
) "netwatch: enabled unit runs the loopback scanner as DynamicUser with CAP_NET_RAW (ping)";
assert lib.assertMsg (
  !(lib.elem 8911 enabled.networking.firewall.allowedTCPPorts)
  && !(lib.elem 8911 (enabled.networking.firewall.interfaces.br0.allowedTCPPorts or [ ]))
) "netwatch: no firewall opening (loopback behind Caddy only)";
assert lib.assertMsg (
  mireo.services.netwatch.enable
  && mireo.services.netwatch.interface == "br0"
  && mireo.services.netwatch.knownHosts.grafana == "10.8.0.2"
  && mireo.services.netwatch.knownHosts.mireo == "10.8.0.1"
  && !(mireo.services.netwatch.knownHosts ? ntfy)
  && mireo.services.netwatch.ulaPrefix == "fd00:cafe:1::"
) "netwatch: enabled on mireo with vm-ips inventory (ntfy alias excluded) + ULA mirror";
assert lib.assertMsg (
  lib.hasInfix "forward_auth 127.0.0.1:9099" caddyVhost
  && lib.hasInfix "reverse_proxy 127.0.0.1:8911" caddyVhost
) "netwatch: https vhost must ldap-guard forward_auth to the loopback app";
assert lib.assertMsg (
  lib.any (r: lib.hasPrefix "netwatch." r) mireo.services.dnsmasq.settings.host-record
  && lib.elem "netwatch.home.arpa" dnsHosts
) "netwatch: dnsmasq + AdGuard (dns VM) must resolve netwatch.home.arpa to mireo";
pkgs.runCommand "netwatch-check"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.iproute2
      pkgs.iputils
      pkgs.curl
    ];
  }
  ''
    python3 ${../scripts/netwatch.py} --selftest

    printf '{"fixturehost": "10.8.0.222"}\n' > known.json
    python3 ${../scripts/netwatch.py} \
      --listen 127.0.0.1 --port 18911 --no-sweep \
      --leases /nonexistent --known-hosts known.json &
    pid=$!
    trap 'kill $pid 2>/dev/null || true' EXIT

    for i in $(seq 1 50); do
      curl -fs http://127.0.0.1:18911/api/hosts | grep -q fixturehost && break
      sleep 0.2
    done
    curl -fs http://127.0.0.1:18911/api/hosts | grep -q '"hostname": "fixturehost"'
    curl -fs http://127.0.0.1:18911/api/hosts | grep -q '"online": false'
    curl -fs http://127.0.0.1:18911/ | grep -q "Geräte im Netz"
    curl -fs http://127.0.0.1:18911/api/hosts | grep -q '"uptimeSec"'
    code=$(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:18911/api/scan)
    test "$code" = 202

    kill $pid
    trap - EXIT
    touch "$out"
  ''
