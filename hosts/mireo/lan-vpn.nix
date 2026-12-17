{
  config,
  lib,
  pkgs,
  ...
}:
let
  lan = "br0";
  tunnel = "wg-lan";
  lan4 = "10.8.0.1";
  lan6 = "fd00:cafe:1::1";
  subnet = "10.8.0.0/24";
  dns = "10.64.0.1";
  port = 5354;
  table = 808;
  # Stay outside Tailscale's reserved 0x00ff0000 mask.
  mark = "0x10000000";
  socket = "/run/lan-vpn.sock";
  rules = pkgs.writeText "lan-vpn.nft" ''
    destroy table inet lan_vpn
    table inet lan_vpn {
      set vpn_macs {
        type ether_addr
      }

      chain dns_redirect {
        type nat hook prerouting priority dstnat - 5; policy accept;
        iifname "${lan}" ether saddr @vpn_macs meta l4proto { tcp, udp } th dport 53 meta nfproto ipv4 dnat ip to ${lan4}:${toString port}
        iifname "${lan}" ether saddr @vpn_macs meta l4proto { tcp, udp } th dport 53 meta nfproto ipv6 dnat ip6 to [${lan6}]:${toString port}
      }

      chain route_lan {
        # After the reverse-path check and DNAT, but before route lookup.
        type filter hook prerouting priority dstnat + 5; policy accept;
        iifname "${lan}" ether saddr @vpn_macs ip daddr != ${subnet} meta mark set meta mark | ${mark}
      }

      chain input {
        type filter hook input priority filter - 10; policy accept;
        # Old conntrack entries must not keep using the normal LAN resolver.
        iifname "${lan}" ether saddr @vpn_macs meta l4proto { tcp, udp } th dport 53 drop
        meta l4proto { tcp, udp } th dport ${toString port} iifname != "${lan}" drop
      }

      chain forward {
        type filter hook forward priority filter - 10; policy accept;
        iifname "${lan}" ether saddr @vpn_macs meta l4proto { tcp, udp } th dport 53 drop
        iifname "${lan}" ether saddr @vpn_macs meta nfproto ipv6 oifname != "${lan}" drop
        iifname "${lan}" ether saddr @vpn_macs oifname != { "${lan}", "${tunnel}" } drop
        iifname "${tunnel}" ct state != { established, related } drop
        oifname "${tunnel}" tcp flags syn tcp option maxseg size set rt mtu
      }

      chain output {
        type filter hook output priority filter; policy accept;
        ip daddr ${dns} oifname != "${tunnel}" drop
      }

      chain postrouting {
        type nat hook postrouting priority srcnat - 5; policy accept;
        oifname "${tunnel}" ip saddr ${subnet} masquerade
      }
    }

    destroy table bridge lan_vpn_dns
    table bridge lan_vpn_dns {
      set vpn_macs {
        type ether_addr
      }
      chain forward {
        # A DNS packet not redirected to mireo must not reach a LAN resolver.
        type filter hook forward priority filter; policy accept;
        ether saddr @vpn_macs meta l4proto { tcp, udp } th dport 53 drop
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
  };
in
{
  assertions = [
    {
      assertion = config.networking.nftables.enable && !config.networking.nftables.flushRuleset;
      message = "LAN VPN needs nftables reloads to leave its runtime tables intact.";
    }
  ];

  systemd.network.networks."30-br0".routingPolicyRules = [
    {
      Family = "ipv4";
      FirewallMark = "${mark}/${mark}";
      Table = table;
      Priority = 10808;
    }
    {
      Family = "ipv4";
      To = "${dns}/32";
      Table = table;
      Priority = 10809;
    }
  ];

  networking.firewall.extraReversePathFilterRules = ''
    iifname "${tunnel}" ct state { established, related } accept
  '';

  users.groups.lan-vpn = { };
  users.users.lan-vpn = {
    isSystemUser = true;
    group = "lan-vpn";
  };

  # Restore the persistent selection before networkd brings up the LAN.
  systemd.services.lan-vpn-rules = {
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
  systemd.services.systemd-networkd = {
    requires = [ "lan-vpn-rules.service" ];
    after = [ "lan-vpn-rules.service" ];
  };

  systemd.sockets.lan-vpn = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = socket;
      SocketGroup = config.services.caddy.group;
      SocketMode = "0660";
    };
  };

  systemd.services.lan-vpn = {
    description = "LAN VPN device switch";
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

  # Local names stay on dnsmasq; only this listener's public DNS uses Mullvad.
  systemd.services.lan-vpn-dns =
    let
      dnsConfig = pkgs.writeText "lan-vpn-dnsmasq.conf" ''
        no-resolv
        no-hosts
        domain-needed
        bogus-priv
        port=${toString port}
        bind-dynamic
        listen-address=${lan4},${lan6}
        server=/home.arpa/${lan4}
        server=${dns}
      '';
    in
    {
      description = "DNS over Mullvad for selected LAN devices";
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
}
