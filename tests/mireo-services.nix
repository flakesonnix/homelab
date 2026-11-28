{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  vm = name: host.microvm.vms.${name}.config.config;
  monero = (vm "monerod").services.monero;
  dns = (vm "dns").services.adguardhome.settings;
  dnsHosts = (vm "dns").networking.hosts;
  serviceNames = {
    music = "10.8.0.1";
    ntfy = "10.8.0.23";
    registry = "10.8.0.20";
  };
in
assert !(host.microvm.vms ? maps);
assert !(vm "communication").services.matrix-synapse.enable;
assert lib.all (volume: volume.image != "matrix-data.img") (vm "communication").microvm.volumes;
assert (vm "communication").services.ntfy-sh.enable;
assert (vm "communication").services.ntfy-sh.settings.base-url == "http://ntfy.home.arpa";
assert
  !(builtins.elem "vm-communication" (
    builtins.attrNames (vm "communication").networking.firewall.interfaces
  ));
assert dns.querylog.interval == "24h" && !(dns.dns ? querylog);
# DNS blocklists: baseline + curated additions, all enabled with unique ids.
assert builtins.length dns.dns.filters == 5;
assert lib.all (f: f.enabled) dns.dns.filters;
assert lib.all (f: f.id != null) dns.dns.filters;
assert lib.any (f: f.name == "Hagezi Multi (ads + trackers + malware)") dns.dns.filters;
assert lib.any (f: f.url == "https://small.oisd.nl/") dns.dns.filters;
assert lib.any (
  f: f.url == "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
) dns.dns.filters;
assert (vm "artifacts").services.dockerRegistry.listenAddress == "0.0.0.0";
assert (vm "artifacts").services.dockerRegistry.storagePath == "/data/registry";
assert !(builtins.elem "postgresql.service" (vm "artifacts").systemd.services.atticd.requires);
assert monero.rpc.restricted && monero.prune;
assert !(lib.hasInfix "rpc-bind-ip=" monero.extraConfig);
assert !(lib.hasInfix "rpc-bind-port=" monero.extraConfig);
assert (vm "remote").services.rustdesk-server.enable;
assert builtins.elem 21117 (vm "remote").networking.firewall.allowedTCPPorts;
assert builtins.elem 21116 (vm "remote").networking.firewall.allowedUDPPorts;
assert lib.hasInfix "--retry-all-errors --retry-max-time 90" host.systemd.services.mopidy.preStart;
assert lib.hasInfix "/health" host.systemd.services.mopidy.preStart;
assert builtins.elem "microvm@jellyfin.service" host.systemd.services.mopidy.wants;
assert host.services.prometheus.exporters.node.enable;
assert host.services.prometheus.exporters.node.listenAddress == "10.8.0.1";
assert lib.all (name: builtins.elem "${name}.home.arpa" dnsHosts.${serviceNames.${name}}) (
  builtins.attrNames serviceNames
);
assert builtins.elem "mireo.home.arpa" dnsHosts."10.8.0.1";
assert builtins.elem "fxsync.home.arpa" dnsHosts."10.8.0.1";
assert lib.all (name: host.services.caddy.virtualHosts ? "http://${name}.home.arpa") [
  "ntfy"
  "registry"
  "attic"
];
assert
  host.services.uptime-kuma-sync.monitors.monero-rpc.target == "http://10.8.0.4:18081/get_info";
assert builtins.elem 25565 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts;
assert builtins.elem 19132 host.networking.firewall.interfaces."tailscale0".allowedUDPPorts;
assert lib.hasInfix "-R ':25565:127.0.0.1:25565' root@gelbetasse.org"
  host.systemd.services."minecraft-tailscale-forward".serviceConfig.ExecStart;
assert !(host.services.uptime-kuma-sync.monitors ? network-services-http);
assert host.services.uptime-kuma-sync.monitors.ntfy.target == "http://ntfy.home.arpa/v1/health";
# Homelab monitor set: more coverage + meaningful site groups/tags.
assert host.services.uptime-kuma-sync.monitors.attic.target == "http://attic.home.arpa/";
assert
  host.services.uptime-kuma-sync.monitors."mireo-metrics".target == "http://10.8.0.1:9100/metrics";
assert host.services.uptime-kuma-sync.monitors."mireo-metrics".tags.role == "metrics";
assert host.services.uptime-kuma-sync.monitors.netbox.group == "Platform";
assert host.services.uptime-kuma-sync.monitors.jellyfin.group == "Apps";
assert host.services.uptime-kuma-sync.monitors.internet.group == "Internet";
assert host.services.uptime-kuma-sync.monitors.rustdesk-relay.group == "Remote";
assert host.services.uptime-kuma-sync.statusPage.theme == "dark";
assert host.services.uptime-kuma-sync.statusPage.showTags;
# Management VM: real NetBox/LibreNMS services, not the old empty stubs.
assert (vm "management").services.netbox.enable;
assert (vm "management").services.librenms.enable;
assert lib.getName (vm "management").services.netbox.package == "netbox";
assert (vm "management").services.netbox.nginx.hostname == "netbox.home.arpa";
assert (vm "management").services.librenms.hostname == "librenms.home.arpa";
assert host.services.caddy.virtualHosts ? "http://netbox.home.arpa";
assert host.services.caddy.virtualHosts ? "http://librenms.home.arpa";
assert lib.any (
  r: lib.hasPrefix "librenms.home.arpa," r
) host.services.dnsmasq.settings.host-record;
assert lib.hasInfix "/api/ipam/ip-addresses/"
  (vm "management").systemd.services.netbox-reconcile.script;
assert lib.hasInfix "http://librenms.home.arpa"
  (vm "management").systemd.services.librenms-reconcile.script;
# Homepage startpage: start.home.arpa alias + generated LAN address tiles.
assert host.services.caddy.virtualHosts ? "http://start.home.arpa";
assert lib.elem "start.home.arpa,dash.home.arpa" host.services.dnsmasq.settings.cname;
assert lib.hasInfix "start.home.arpa" (vm "dash").services.homepage-dashboard.allowedHosts;
assert lib.any (group: group ? "LAN addresses") (vm "dash").services.homepage-dashboard.services;
pkgs.testers.runNixOSTest {
  name = "mireo-services";
  nodes.machine = { lib, pkgs, ... }: {
    imports = [
      ../modules/nixos/lucy-services.nix
      ../modules/nixos/attic.nix
      ../modules/nixos/registry.nix
      ../modules/nixos/ntfy.nix
      ../modules/nixos/rustdesk.nix
      ../modules/nixos/cups.nix
    ];
    virtualisation.memorySize = 2048;
    environment.systemPackages = [
      pkgs.curl
      pkgs.dig
    ];
    networking.hosts = dnsHosts;
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        interface = "lo";
        bind-interfaces = true;
        no-hosts = true;
        no-resolv = true;
        inherit (host.services.dnsmasq.settings) host-record cname;
      };
    };
    services.adguardhome = {
      enable = true;
      mutableSettings = false;
      settings = {
        http.address = "127.0.0.1:3000";
        dns = {
          bind_hosts = [ "127.0.0.2" ];
          port = 53;
          upstream_dns = [ "127.0.0.1" ];
          bootstrap_dns = [ "127.0.0.1" ];
          hostsfile_enabled = true;
        };
      };
    };
    services.prometheus.exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      inherit (host.services.prometheus.exporters.node) enabledCollectors;
    };
    lucy.services = {
      attic.enable = true;
      registry.enable = true;
      ntfy.enable = true;
      rustdesk.enable = true;
    };
    lucy.cups = {
      enable = true;
      inherit ((vm "cups").lucy.cups) extraConf;
      printers = [
        {
          name = "offline-printer";
          deviceUri = "ipp://192.0.2.1/ipp/print";
          model = "drv:///sample.drv/generic.ppd";
          isDefault = true;
        }
      ];
    };
    # Exercise privileged port binding, as both services use port 80 in
    # production. Separate loopback IPs keep this single-node fixture small.
    services.atticd.settings.listen = lib.mkForce "127.0.0.1:80";
    services.ntfy-sh.settings.listen-http = lib.mkForce "127.0.0.2:80";
    services.monero = {
      enable = true;
      inherit (monero) rpc prune;
      extraConfig = monero.extraConfig + "\noffline=1\n";
    };
    # Exercise the host's real readiness command against a delayed backend.
    systemd.services.mopidy-backend-readiness = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script =
        lib.replaceStrings
          [ "http://${host.lucy.services.mopidy.jellyfinHost}/health" ]
          [ "http://127.0.0.1:8096/health" ]
          host.systemd.services.mopidy.preStart;
    };
    systemd.services.test-jellyfin-health = {
      wantedBy = [ "multi-user.target" ];
      script = ''
        sleep 3
        exec ${pkgs.python3}/bin/python3 -m http.server 8096 --bind 127.0.0.1 \
          --directory ${pkgs.writeTextDir "health" "Healthy"}
      '';
    };
    # Test-only signing key: exercise the legacy environment-variable migration
    # without reading or replacing any production credentials.
    systemd.services.test-attic-key = {
      before = [ "attic-secrets-setup.service" ];
      requiredBy = [ "attic-secrets-setup.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        mkdir -p /run/secrets/artifacts
        printf 'ATTIC_SERVER_TOKEN_RS256_SECRET=' > /run/secrets/artifacts/attic-env
        ${pkgs.openssl}/bin/openssl genrsa -traditional 2048 2>/dev/null \
          | ${pkgs.coreutils}/bin/base64 -w0 >> /run/secrets/artifacts/attic-env
        printf '\n' >> /run/secrets/artifacts/attic-env
      '';
    };
  };
  testScript = ''
    machine.start()
    for unit in [
        "atticd.service", "docker-registry.service", "ntfy-sh.service",
        "rustdesk-signal.service", "rustdesk-relay.service", "monero.service", "cups.service",
        "mopidy-backend-readiness.service", "dnsmasq.service", "adguardhome.service",
        "prometheus-node-exporter.service"
    ]:
        machine.wait_for_unit(unit)
    for port in [80, 631, 5000, 18081, 21116, 21117]:
        machine.wait_for_open_port(port)
    machine.wait_until_succeeds("curl -fsS http://127.0.0.2/v1/health")
    machine.succeed("curl -fsS http://127.0.0.1:5000/v2/")
    machine.succeed("curl -fsS http://127.0.0.1:18081/get_info")
    machine.succeed("${pkgs.cups}/bin/lpstat -p offline-printer")
    machine.succeed("curl -fsS -H 'Host: cups.home.arpa' http://127.0.0.1:631/")
    machine.succeed("curl -fsS http://127.0.0.1:9100/metrics -o /tmp/node-metrics")
    machine.succeed("grep -q '^node_systemd_unit_state' /tmp/node-metrics")
    for resolver in ["127.0.0.1", "127.0.0.2"]:
        for name, ip in ${builtins.toJSON serviceNames}.items():
            machine.succeed(f"dig @{resolver} {name}.home.arpa A +short | grep -Fx {ip}")
            suffix = ip.rsplit(".", 1)[1]
            machine.succeed(f"dig @{resolver} {name}.home.arpa AAAA +short | grep -Fx fd00:cafe:1::{suffix}")
    machine.succeed("test -s /data/attic/server.db")
    machine.succeed("test -d /data/registry")
    machine.succeed("test -f /data/rustdesk/id_ed25519")
    machine.succeed("grep -q '^ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=' /run/attic-secrets/server.env")
    machine.fail("systemctl is-active matrix-synapse.service")
    machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")
  '';
}
