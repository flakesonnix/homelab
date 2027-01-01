{
  config,
  lib,
  pkgs,
  ...
}:
let
  lan = "br0";
  lan4 = "10.8.0.1";
  lan6 = "fd00:cafe:1::1";
  subnet = "10.8.0.0/24";
  dns = "10.64.0.1"; # Mullvad DNS, reachable inside every tunnel
  adguardIp = (import ./vm-ips.nix).dns; # filtering resolver (dns guest, 10.8.0.30)
  socket = "/run/lan-vpn.sock";

  # Exit countries: static tunnels (lan-vpn-exits.nix, systemd-started,
  # nft sets/rules generated below) plus every other Mullvad location
  # (lan-vpn-relays.nix). Dynamic tunnels stay down until lan-vpn.py
  # creates their nft set + mark rule + ip rule and starts wg-quick on
  # demand — so any country works and any number of clients can use
  # different countries at the same time. Single source (with
  # mullvad-wg.nix) for table/mark/iface/dir allocation.
  staticExits = import ./lan-vpn-exits.nix;
  relays = map (r: r // { label = r.country; }) (import ./lan-vpn-relays.nix);
  exits = staticExits ++ relays;
  defaultExit = lib.findFirst (e: e.default) (lib.head exits) exits;

  # Blocker profiles = DNS paths, each with its own lan-vpn-dns listener:
  #   none    -> Mullvad DNS inside the (default) tunnel, unfiltered
  #   adguard -> AdGuard Home (the LAN-wide filter lists)
  #   strict  -> local bonus blocklist in front of AdGuard
  # The exit country stays independent: a DE-exit device with blocker
  # "none" sends its (encrypted) DNS via the NL tunnel to Mullvad DNS.
  blockers = [
    {
      id = "none";
      label = "Keine Blocker";
      desc = "Mullvad-DNS im Tunnel, ungefiltert";
      port = 5354;
      upstream = dns;
      unit = "lan-vpn-dns";
      extra = "";
    }
    {
      id = "adguard";
      label = "Standard";
      desc = "AdGuard Home (Ads, Tracker, Malware)";
      port = 5355;
      upstream = adguardIp;
      unit = "lan-vpn-dns-adguard";
      extra = "";
    }
    {
      id = "strict";
      label = "Strikt";
      desc = "AdGuard + lokale Zusatz-Blocklist";
      port = 5356;
      upstream = adguardIp;
      unit = "lan-vpn-dns-strict";
      extra = lib.concatMapStrings (d: "address=/${d}/0.0.0.0\n") (import ./lan-vpn-blocklist.nix);
    }
  ];

  rules = pkgs.writeText "lan-vpn.nft" ''
    destroy table inet lan_vpn
    table inet lan_vpn {
      ${lib.concatMapStrings (e: ''
        set vpn_${e.id} {
          type ether_addr
        }
      '') staticExits}
      ${lib.concatMapStrings (b: ''
        set dns_${b.id} {
          type ether_addr
        }
      '') blockers}
      set vpn_all {
        type ether_addr
      }

      chain dns_redirect {
        type nat hook prerouting priority dstnat - 5; policy accept;
        ${lib.concatMapStrings (b: ''
          iifname "${lan}" ether saddr @dns_${b.id} meta l4proto { tcp, udp } th dport 53 meta nfproto ipv4 dnat ip to ${lan4}:${toString b.port}
          iifname "${lan}" ether saddr @dns_${b.id} meta l4proto { tcp, udp } th dport 53 meta nfproto ipv6 dnat ip6 to [${lan6}]:${toString b.port}
        '') blockers}
      }

      chain route_lan {
        # After the reverse-path check and DNAT, but before route lookup.
        type filter hook prerouting priority dstnat + 5; policy accept;
        ${lib.concatMapStrings (e: ''
          iifname "${lan}" ether saddr @vpn_${e.id} ip daddr != ${subnet} meta mark set meta mark | ${e.mark}
        '') staticExits}
      }

      chain input {
        type filter hook input priority filter - 10; policy accept;
        # Old conntrack entries must not keep using the normal LAN resolver.
        iifname "${lan}" ether saddr @vpn_all meta l4proto { tcp, udp } th dport 53 drop
        ${lib.concatMapStrings (b: ''
          meta l4proto { tcp, udp } th dport ${toString b.port} iifname != "${lan}" drop
        '') blockers}
      }

      chain forward {
        type filter hook forward priority filter - 10; policy accept;
        iifname "${lan}" ether saddr @vpn_all meta l4proto { tcp, udp } th dport 53 drop
        iifname "${lan}" ether saddr @vpn_all meta nfproto ipv6 oifname != "${lan}" drop
        # VPN devices may only egress via LAN (local) or ANY wg-lan*
        # tunnel (static + on-demand dynamic countries alike).
        iifname "${lan}" ether saddr @vpn_all oifname != "${lan}" oifname != "wg-lan*" drop
        iifname "wg-lan*" ct state != { established, related } drop
        oifname "wg-lan*" tcp flags syn tcp option maxseg size set rt mtu
      }

      chain output {
        type filter hook output priority filter; policy accept;
        ip daddr ${dns} oifname != "${defaultExit.iface}" drop
      }

      chain postrouting {
        type nat hook postrouting priority srcnat - 5; policy accept;
        oifname "wg-lan*" ip saddr ${subnet} masquerade
      }
    }

    destroy table bridge lan_vpn_dns
    table bridge lan_vpn_dns {
      set vpn_all {
        type ether_addr
      }
      chain forward {
        # A DNS packet not redirected to mireo must not reach a LAN resolver.
        type filter hook forward priority filter; policy accept;
        ether saddr @vpn_all meta l4proto { tcp, udp } th dport 53 drop
      }
    }
  '';
  controller = "${pkgs.python3}/bin/python3 ${./lan-vpn.py}";
  sandbox = {
    User = "lan-vpn";
    Group = "lan-vpn";
    StateDirectory = "lan-vpn";
    StateDirectoryMode = "0700";
    UMask = "0077";
    AmbientCapabilities = [ "CAP_NET_ADMIN" ];
    CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    ProtectKernelTunables = true;
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_NETLINK"
    ];
  };
  env = {
    LAN_VPN_RULES = rules;
    LAN_VPN_NFT = "${pkgs.nftables}/bin/nft";
    LAN_VPN_WG = "${pkgs.wireguard-tools}/bin/wg";
    LAN_VPN_WG_QUICK = "${pkgs.wireguard-tools}/bin/wg-quick";
    LAN_VPN_IP = "${pkgs.iproute2}/bin/ip";
    LAN_VPN_LAN_IFACE = lan;
    LAN_VPN_SUBNET = subnet;
    LAN_VPN_DEFAULT_EXIT = defaultExit.id;
    # wg-quick (on-demand dynamic tunnels) shells out to these.
    PATH = lib.mkForce (
      lib.makeBinPath (
        with pkgs;
        [
          bash
          coreutils
          gnugrep
          gnused
          iproute2
          wireguard-tools
          kmod
          procps
        ]
      )
    );
    LAN_VPN_EXITS = builtins.toJSON (
      map (e: {
        inherit (e)
          default
          id
          label
          city
          flag
          iface
          dir
          table
          mark
          static
          ;
      }) exits
    );
    LAN_VPN_BLOCKERS = builtins.toJSON (
      map (b: {
        inherit (b)
          id
          label
          desc
          port
          ;
      }) blockers
    );
  };

  mkDnsService =
    b:
    let
      dnsConfig = pkgs.writeText "lan-vpn-dns-${b.id}.conf" ''
        no-resolv
        no-hosts
        domain-needed
        bogus-priv
        port=${toString b.port}
        bind-dynamic
        listen-address=${lan4},${lan6}
        server=/home.arpa/${lan4}
        server=/intrnl.home.arpa/${lan4}
        server=${b.upstream}
        ${b.extra}
      '';
    in
    lib.nameValuePair b.unit {
      description = "DNS for LAN VPN devices: ${b.label} (${b.desc})";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network.target"
        "lan-vpn-rules.service"
      ];
      requires = [ "lan-vpn-rules.service" ];
      serviceConfig = {
        ExecStart = "${pkgs.dnsmasq}/bin/dnsmasq --keep-in-foreground --conf-file=${dnsConfig}";
        DynamicUser = true;
        Restart = "on-failure";
      };
    };
in
{
  assertions = [
    {
      assertion = config.networking.nftables.enable && !config.networking.nftables.flushRuleset;
      message = "LAN VPN needs nftables reloads to leave its runtime tables intact.";
    }
    {
      assertion = lib.count (e: e.default) exits == 1;
      message = "LAN VPN: exactly one exit must be marked default (lan-vpn-exits.nix).";
    }
  ];

  # Static exits only; dynamic countries get their ip rules from
  # lan-vpn.py at runtime (same mark scheme, mask 0xff000000).
  systemd.network.networks."30-br0".routingPolicyRules =
    lib.imap0 (i: e: {
      Family = "ipv4";
      FirewallMark = "${e.mark}/0xff000000";
      Table = e.table;
      Priority = 10808 + i;
    }) staticExits
    ++ [
      {
        # Local DNS upstreams to Mullvad DNS leave via the default tunnel.
        Family = "ipv4";
        To = "${dns}/32";
        Table = defaultExit.table;
        Priority = 10900;
      }
    ];

  networking.firewall.extraReversePathFilterRules = ''
    iifname "wg-lan*" ct state { established, related } accept
  '';

  users.groups.lan-vpn = { };
  users.users.lan-vpn = {
    isSystemUser = true;
    group = "lan-vpn";
  };

  systemd.sockets.lan-vpn = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = socket;
      SocketGroup = config.services.caddy.group;
      SocketMode = "0660";
    };
  };

  # Restore the persistent selection before networkd brings up the LAN.
  # Local names stay on dnsmasq; only the "none" listener's public DNS
  # uses Mullvad (via the default tunnel). adguard/strict listeners
  # forward to AdGuard Home instead — see blockers above.
  systemd.services = {
    lan-vpn-rules = {
      description = "Install LAN VPN routing and restore selected devices";
      wantedBy = [ "network-pre.target" ];
      before = [ "network-pre.target" ];
      unitConfig.DefaultDependencies = false;
      after = [
        "local-fs.target"
        "systemd-sysusers.service"
      ];
      reloadIfChanged = true;
      environment = env;
      serviceConfig = sandbox // {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${controller} load";
        ExecReload = "${controller} load";
        ExecStop = "${controller} unload";
      };
    };
    systemd-networkd = {
      requires = [ "lan-vpn-rules.service" ];
      after = [ "lan-vpn-rules.service" ];
    };
    lan-vpn = {
      description = "LAN VPN device switch + dashboard";
      requires = [ "lan-vpn-rules.service" ];
      after = [ "lan-vpn-rules.service" ];
      environment = env // {
        LAN_VPN_LEASES = builtins.head config.services.dnsmasq.settings.dhcp-leasefile;
      };
      serviceConfig = sandbox // {
        ExecStart = "${controller} serve";
        Restart = "on-failure";
      };
    };
  }
  // lib.listToAttrs (map mkDnsService blockers);
}
