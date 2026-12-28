# DNS filtering microVM: AdGuard Home (blocklists only).
# dnsmasq on the host stays authoritative for LAN DHCP+DNS; AdGuard is a
# filtering frontend (DHCP advertises .30 first, host .1 as fallback).
# /etc/hosts records (A+AAAA+aliases, served via hostsfile_enabled) are
# generated from hosts/mireo/vm-ips.nix (single source stays).
{ lib, ... }:
let
  vmIps = import ./vm-ips.nix;
  web = import ../../data/network/sso-web.nix;
  loginHosts = lib.genAttrs (map (host: lib.removeSuffix ".home.arpa" host) (
    lib.attrNames (web.gateway // web.native)
  )) (_: "10.8.0.1");
  lastOctetOf = ip: lib.last (lib.splitString "." ip);
  # CNAME-equivalents as extra hosts names (AdGuard rewrites serve A, so
  # aliases ride on the target's lines — same answers, no CNAME needed).
  aliases = lib.filterAttrs (name: _: !(loginHosts ? ${name})) {
    prometheus = "grafana";
    media = "jellyfin";
    # status.* is the host Caddy redirect vhost (.1), not the kuma guest.
    status = "mireo";
    adguard = "dns";
    music = "mireo";
    ntfy = "matrix";
    # Guest hostnames (mk-microvm sets networking.hostName = spec name)
    # for renamed VMs whose DNS key differs from the spec name.
    artifacts = "attic";
    communication = "matrix";
    documents = "paperless";
    devops = "woodpecker";
    remote = "rustdesk";
  };
  aliasNamesFor =
    host:
    lib.concatLists (
      lib.mapAttrsToList (
        alias: target:
        lib.optionals (target == host) [
          "${alias}.intrnl.home.arpa"
          "${alias}.home.arpa"
          alias
        ]
      ) aliases
    );
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "dns";
      ip = vmIps.dns;
      mem = 256; # RAM audit 4 (2026-12-23): guest used 143M of 330M
      vcpu = 1;
      tcpPorts = [
        22
        53
        3000
      ];
      udpPorts = [ 53 ];
      volumes = [
        {
          image = "adguard-data.img";
          mountPoint = "/var/lib/AdGuardHome";
          size = 512;
          user = "adguardhome";
          group = "adguardhome";
        }
      ];
      config = {
        imports = [
          (import ../../modules/nixos/dns-adguard.nix)
          (import ./ldap-web-guard.nix [ 3000 ])
        ];
        lucy.services.dns = {
          enable = true;
          domain = "intrnl.home.arpa";
          upstream = [
            "9.9.9.9"
            "1.1.1.1"
          ];
          blocklists = [ ];
        };
        users.users.adguardhome = {
          isSystemUser = true;
          group = "adguardhome";
        };
        users.groups.adguardhome = { };
        # Upstream unit uses DynamicUser+StateDirectory — collides with the
        # mounted volume (exit 238, same trap as uptime-kuma/pocket-id/dash).
        systemd.services.adguardhome.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "adguardhome";
          Group = "adguardhome";
        };
        # Static records for every LAN host (A+AAAA+aliases). Served by
        # AdGuard via hostsfile_enabled; doubles as the guest's own hosts.
        # networking.hosts shape: { "IP" = [ names ]; }.
        networking.hosts =
          let
            # Aliases live on their actual shared guests, not on the reserved
            # IPs of the never-started standalone VMs.
            base =
              builtins.removeAttrs vmIps [
                # Alias reservation only (ntfy lives in the comm guest).
                "ntfy"
              ]
              // loginHosts
              // {
                mireo = "10.8.0.1";
                auth = "10.8.0.1";
                # Static lucy-ca apt repo (host Caddy vhost), not an SSO app.
                apt = "10.8.0.1";
                sso = "10.8.0.1";
              };
            namesFor =
              name:
              (
                [
                  "${name}.intrnl.home.arpa"
                  "${name}.home.arpa"
                  name
                ]
                ++ aliasNamesFor name
              );
            # Several app names resolve to Caddy's one address. Group first:
            # mapAttrs' keyed by IP would silently keep only the last name.
            v4 = lib.mapAttrs (_: names: lib.concatMap namesFor names) (
              lib.groupBy (name: base.${name}) (lib.attrNames base)
            );
            v6 = lib.mapAttrs' (ip: names: lib.nameValuePair "fd00:cafe:1::${lastOctetOf ip}" names) v4;
          in
          v4 // v6;
        # Static IPv4 (DHCP would be circular for DNS infra; dnsmasq hands
        # out .30 statically via reservation anyway).
        # ULA mirrors microvm-base (10.8.0.N -> fd00:cafe:1::N); the address
        # list REPLACES base's, so both families are listed explicitly.
        systemd.network.networks."20-lan" = {
          address = [
            "${vmIps.dns}/24"
            "fd00:cafe:1::${lastOctetOf vmIps.dns}/64"
          ];
          routes = [ { Gateway = "10.8.0.1"; } ];
          networkConfig = {
            DHCP = lib.mkForce false;
            DNS = [ "127.0.0.1" ];
          };
        };
        # AdGuard binds 0.0.0.0:53 — systemd-resolved's stub listeners
        # (127.0.0.53:53, 127.0.0.54:53) would steal the bind (EADDRINUSE)
        # and kill LAN DNS. The guest resolves via 127.0.0.1 = AdGuard
        # itself (networkd DNS above), so resolved is expendable here.
        services.resolved.enable = lib.mkForce false;
        services.adguardhome = {
          enable = true;
          settings = {
            users = lib.mkForce [ ];
            # These are top-level AdGuard settings, not children of dns.
            # Keep query history bounded on the small persistent volume.
            querylog = {
              enabled = true;
              interval = "24h";
            };
            statistics.interval = "24h";
            dns = {
              bind_hosts = [
                "0.0.0.0"
                "::"
              ];
              port = 53;
              bootstrap_dns = [
                "9.9.9.9"
                "1.1.1.1"
              ];
              # Public upstreams directly: host dnsmasq REFUSES queries with
              # the DO bit (no DNSSEC in its build) and AdGuard always sets
              # it upstream — .1 as upstream broke all external resolution
              # (seen 2026-10-05, REFUSED). LAN names never leave anyway
              # (local_domain_name + hostsfile answer them locally).
              upstream_dns = [
                "9.9.9.9"
                "1.1.1.1"
                "2620:fe::9"
                "2606:4700:4700::1111"
              ];
              local_domain_name = "intrnl.home.arpa";
              hostsfile_enabled = true;
              protection_enabled = true;
              filtering_enabled = true;
              filters = [
                {
                  enabled = true;
                  url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
                  name = "AdGuard DNS filter";
                  id = 1;
                }
                {
                  enabled = true;
                  url = "https://adaway.org/hosts.txt";
                  name = "AdAway Default Blocklist";
                  id = 2;
                }
                # Ads/trackers/malware/phishing in one maintained list.
                {
                  enabled = true;
                  url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/multi.txt";
                  name = "Hagezi Multi (ads + trackers + malware)";
                  id = 3;
                }
                # Low-false-positive ads companion; OISD big (~220k rules)
                # overlaps Hagezi and costs memory in this 384 MB guest.
                {
                  enabled = true;
                  url = "https://small.oisd.nl/";
                  name = "OISD Small (ads, low false positives)";
                  id = 4;
                }
                # Classic baseline hosts file (ads + known bad hosts).
                {
                  enabled = true;
                  url = "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts";
                  name = "StevenBlack Unified Hosts";
                  id = 5;
                }
              ];
            };
            # NOTE: no dhcp section on purpose — host dnsmasq owns DHCP.
          };
        };
      };
    })
  ];
}
