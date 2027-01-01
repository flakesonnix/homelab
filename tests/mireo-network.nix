{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.mireo.config;
  nets = cfg.systemd.network.networks;
  wan = nets."10-wan";
  onboard = nets."20-lan-onboard";
  x550f0 = nets."21-lan-x550-f0";
  x550f1 = nets."22-lan-x550-f1";
  br0 = nets."30-br0";
  natLan = cfg.networking.nftables.tables.nat-lan.content or "";
  nat66 = cfg.networking.nftables.tables.nat66.content or "";
in
# Interface names shift with PCI enumeration: with the SAS card at
# 01:00.0 present the RTL8125 WAN nic is enp4s0, without it enp3s0
# (X550 ports likewise enp3s0f0/f1 vs enp2s0f0/f1). Matching by name
# silently dropped WAN static IPv4, LAN bridge ports and NAT
# masquerade on 2026-12-25 when the card dropped off the bus, so the
# WAN/LAN units match by MAC and .link files pin stable names by MAC
# (wan0/lan0/lan1/lan2) for the name-based consumers (NAT, firewall,
# fritzbox serving). br0 itself matches by its stable netdev name;
# PD uses :self/:auto.
assert lib.assertMsg (
  (wan.matchConfig.MACAddress or "") == "90:de:80:b7:77:97"
  && !(wan.matchConfig ? Name)
  && lib.elem "192.168.178.25/24" (wan.address or [ ])
) "mireo: 10-wan must match the RTL8125 by MAC and keep static 192.168.178.25/24";
assert lib.assertMsg
  (
    (cfg.systemd.network.links."10-wan".matchConfig.MACAddress or "") == "90:de:80:b7:77:97"
    && (cfg.systemd.network.links."10-wan".linkConfig.Name or "") == "wan0"
    && (cfg.systemd.network.links."20-lan-onboard".linkConfig.Name or "") == "lan0"
    && (cfg.systemd.network.links."21-lan-x550-f0".linkConfig.Name or "") == "lan1"
    && (cfg.systemd.network.links."22-lan-x550-f1".linkConfig.Name or "") == "lan2"
  )
  "mireo: .link files must pin wan0/lan0/lan1/lan2 by MAC (stable names for nftables/firewall/serving)";
assert lib.assertMsg
  (
    (onboard.matchConfig.MACAddress or "") == "4c:ed:fb:3c:aa:88"
    && (x550f0.matchConfig.MACAddress or "") == "3c:ec:ef:28:0a:8a"
    && (x550f1.matchConfig.MACAddress or "") == "3c:ec:ef:28:0a:8b"
    && onboard.networkConfig.Bridge == "br0"
    && x550f0.networkConfig.Bridge == "br0"
    && x550f1.networkConfig.Bridge == "br0"
  )
  "mireo: LAN ports must match onboard + X550 NICs by MAC and join br0 (AP515 Freifunk leg switches inside the AP, no mireo VLAN patch)";
assert lib.assertMsg
  (
    cfg.networking.nat.enable == false
    && toString (cfg.boot.kernel.sysctl."net.ipv4.ip_forward" or "") == "1"
    && lib.hasInfix ''iifname "br0" oifname { "wan0", "enp3s0", "enp4s0" } masquerade'' natLan
    && lib.hasInfix ''oifname { "wan0", "enp3s0", "enp4s0" } ip6 saddr fd00:cafe:1::/64 masquerade'' nat66
  )
  "mireo: NAT must be nftables nat-lan/nat66 on wan0 + pre-reboot enp3s0/enp4s0 (.link rename applies only at boot), ipv4 forwarding on";
assert lib.assertMsg
  (
    lib.hasInfix
      ''iifname { "wan0", "enp3s0", "enp4s0" } ip saddr 192.168.178.1 udp dport 10000-65535 accept''
      (cfg.networking.firewall.extraInputRules or "")
    && lib.all (i: lib.elem i (cfg.lucy.services.fritzbox.serveInterfaces or [ ])) [
      "wan0"
      "enp3s0"
      "enp4s0"
    ]
  )
  "mireo: FritzBox RTP input + TR-064 file serving must match wan0 and pre-reboot enp3s0/enp4s0 (.link rename applies only at boot)";
assert lib.assertMsg (
  # Parent rule required: without it tmpfiles creates /var/lib/asterisk/fax
  # as root, refuses the children ("unsafe path transition") and the fax
  # spools never exist (mireo, 2027-01-01).
  lib.elem "d /var/lib/asterisk/fax 0755 asterisk asterisk - -" cfg.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/inbox 0755 asterisk asterisk - -" cfg.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/outbox 0755 asterisk asterisk - -" cfg.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/queued 0755 asterisk asterisk - -" cfg.systemd.tmpfiles.rules
) "mireo: tmpfiles must create the fax parent dir asterisk-owned before the spool subdirs";
assert lib.assertMsg (
  (wan.dhcpPrefixDelegationConfig.UplinkInterface or "") == ":self"
  && !((br0.dhcpPrefixDelegationConfig or { }) ? UplinkInterface)
) "mireo: PD uplink must be :self on WAN and unset (:auto) on br0 — no pinned interface name";
pkgs.runCommand "mireo-network-check" { } ''
  touch "$out"
''
