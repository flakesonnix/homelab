/*
  * netwatch: cute router dashboard + LAN inventory WebUI
  * (scripts/netwatch.py, stdlib only)
  *
  * Answers "which IPs are currently active/reachable in the LAN" on
  * mireo: periodic active sweep (ICMP ping + TCP 22/80/443 fallback)
  * over the LAN subnet, merged with the kernel neighbor table
  * (ARP/NDP, gives MACs), dnsmasq leases (hostnames/expiry) and a
  * static inventory rendered from hosts/mireo/vm-ips.nix
  * (services.netwatch.knownHosts) so down guests still show as
  * known-but-offline. Optional ULA mirror (fd00:cafe:1::<last octet>)
  * groups each static IPv4 with its IPv6 twin.
  *
  * Loopback only: the WebUI is exposed via Caddy + ldap-guard
  * (https://netwatch.home.arpa, settings.nix) — a full network map
  * must not ride on plain LAN trust like Grafana does. No firewall
  * opening anywhere.
  *
  * Debugging: CLI on the host: `netwatch --once` (table) /
  * `netwatch --once --json`; journal shows scan errors only.
*/
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.netwatch;
  knownHostsJson = pkgs.writeText "netwatch-known-hosts.json" (builtins.toJSON cfg.knownHosts);
  subnetArgs = lib.concatMapStringsSep " " (s: "--subnet ${s}") cfg.subnets;
  ulaArg = lib.optionalString (cfg.ulaPrefix != "") " --ula-prefix ${cfg.ulaPrefix}";
in
{
  options.services.netwatch = {
    enable = lib.mkEnableOption "LAN inventory WebUI (active sweep + neighbor table + dnsmasq leases)";

    listen = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Bind address. Loopback-only by design (Caddy + ldap-guard in front).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8911;
      description = "Loopback HTTP port (Caddy reverse-proxies here).";
    };

    interface = lib.mkOption {
      type = lib.types.str;
      default = "br0";
      description = "Limit the neighbor table to this device (empty = all devices).";
    };

    subnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "10.8.0.0/24" ];
      description = "CIDRs swept actively every scan (IPv4 LAN; IPv6 hosts arrive via neigh/leases/static).";
    };

    scanIntervalSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds between background scans (plus manual rescan via the UI).";
    };

    probePorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [
        22
        80
        443
      ];
      description = "TCP ports probed per swept host: any connect counts as reachable (ICMP-blocked devices) and is listed in the UI.";
    };

    leaseFile = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/dnsmasq/dnsmasq.leases";
      description = "dnsmasq lease file (nixpkgs dnsmasq default; missing file = no lease data, not an error).";
    };

    ulaPrefix = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Optional IPv6 mirror prefix like "fd00:cafe:1::": static IPv4
        knownHosts entries gain the ULA twin with the same last octet
        (mirrors hosts/mireo/microvm-base.nix addressing). Empty disables.
      '';
    };

    knownHosts = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = ''
        Static inventory, name -> IPv4 (typically vm-ips.nix plus host
        and physical devices). Shown even while offline; names win
        over reverse DNS but not over lease hostnames.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.listen == "127.0.0.1" || cfg.listen == "::1";
        message = "services.netwatch: listen must stay loopback (Caddy + ldap-guard terminate LAN access).";
      }
      {
        assertion = lib.all (s: lib.hasInfix "/" s) cfg.subnets;
        message = "services.netwatch: every subnet must be CIDR notation (e.g. \"10.8.0.0/24\").";
      }
    ];

    systemd.services.netwatch = {
      description = "netwatch: router dashboard + LAN inventory (active IPs on br0)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "sys-devices-virtual-net-br0.device"
      ];
      wants = [ "network-online.target" ];
      bindsTo = lib.optional (cfg.interface != "") "sys-devices-virtual-net-${cfg.interface}.device";
      environment.PATH = lib.mkForce (
        lib.makeBinPath [
          pkgs.iproute2
          pkgs.iputils
        ]
      );
      serviceConfig = {
        ExecStart = ''
          ${pkgs.python3}/bin/python3 ${../../scripts/netwatch.py} \
            --listen ${cfg.listen} --port ${toString cfg.port} \
            --interface ${cfg.interface} ${subnetArgs} \
            --probe-ports ${lib.concatMapStringsSep "," toString cfg.probePorts} \
            --leases ${cfg.leaseFile} --known-hosts ${knownHostsJson} \
            --interval ${toString cfg.scanIntervalSec}${ulaArg}'';
        DynamicUser = true;
        Restart = "on-failure";
        RestartSec = 5;
        # ping needs raw ICMP; ambient cap progates to the ping child
        # (same pattern as lan-vpn's CAP_NET_ADMIN).
        AmbientCapabilities = [ "CAP_NET_RAW" ];
        CapabilityBoundingSet = [ "CAP_NET_RAW" ];
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
          "AF_UNIX"
        ];
      };
    };

    # One-shot CLI on the host: same merged inventory as the WebUI.
    environment.systemPackages = [
      (pkgs.writeShellApplication {
        name = "netwatch";
        runtimeInputs = [
          pkgs.iproute2
          pkgs.iputils
        ];
        text = ''
          exec ${pkgs.python3}/bin/python3 ${../../scripts/netwatch.py} --once \
            --interface ${cfg.interface} ${subnetArgs} \
            --probe-ports ${lib.concatMapStringsSep "," toString cfg.probePorts} \
            --leases ${cfg.leaseFile} --known-hosts ${knownHostsJson}${ulaArg} "$@"
        '';
      })
    ];
  };
}
