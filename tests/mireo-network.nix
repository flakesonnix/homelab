{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.mireo.config;
  nets = cfg.systemd.network.networks;
  wan = nets."10-wan";
  onboard = nets."20-freifunk-onboard";
  x550f0 = nets."21-lan-x550-f0";
  x550f1 = nets."22-lan-x550-f1";
  brff = nets."31-br-ff";
  ap515vlan40 = nets."24-ap515-vlan40";
  brffDev = cfg.systemd.network.netdevs."31-br-ff";
  ap515vlan40Dev = cfg.systemd.network.netdevs."24-ap515-vlan40";
  br0 = nets."30-br0";
  natLan = cfg.networking.nftables.tables.nat-lan.content or "";
  nat66 = cfg.networking.nftables.tables.nat66.content or "";
in
# Interface names shift with PCI enumeration: with the SAS card at
# 01:00.0 present the RTL8125 WAN nic is enp4s0, without it enp3s0
# (X550 ports likewise enp3s0f0/f1 vs enp2s0f0/f1). Matching by name
# silently dropped WAN static IPv4, LAN bridge ports and NAT
# masquerade on 2026-12-25 when the card dropped off the bus, so the
# WAN/LAN units match by MAC and NAT covers both WAN names (br0
# itself matches by its stable netdev name; PD uses :self/:auto).
assert lib.assertMsg (
  (wan.matchConfig.MACAddress or "") == "90:de:80:b7:77:97"
  && !(wan.matchConfig ? Name)
  && lib.elem "192.168.178.25/24" (wan.address or [ ])
) "mireo: 10-wan must match the RTL8125 by MAC and keep static 192.168.178.25/24";
assert lib.assertMsg
  (
    (onboard.matchConfig.MACAddress or "") == "4c:ed:fb:3c:aa:88"
    && (x550f0.matchConfig.MACAddress or "") == "3c:ec:ef:28:0a:8a"
    && (x550f1.matchConfig.MACAddress or "") == "3c:ec:ef:28:0a:8b"
    # Onboard is the ff-bb LAN leg (br-ff), X550 ports stay homelab br0.
    && onboard.networkConfig.Bridge == "br-ff"
    && x550f0.networkConfig.Bridge == "br0"
    && x550f1.networkConfig.Bridge == "br0"
  )
  "mireo: LAN ports must match onboard + X550 NICs by MAC; onboard joins br-ff (Freifunk), X550 ports br0";
assert lib.assertMsg (
  (brffDev.netdevConfig.Kind or "") == "bridge"
  && (brffDev.netdevConfig.Name or "") == "br-ff"
  && (ap515vlan40Dev.netdevConfig.Kind or "") == "vlan"
  && (ap515vlan40Dev.netdevConfig.Name or "") == "enp2s0f0.40"
  && (ap515vlan40Dev.vlanConfig.Id or 0) == 40
  && (ap515vlan40.networkConfig.Bridge or "") == "br-ff"
) "mireo: br-ff must patch AP515 VLAN 40 (enp2s0f0.40) untagged to the ff-bb LAN leg";
assert lib.assertMsg (
  cfg.networking.nat.enable == false
  && toString (cfg.boot.kernel.sysctl."net.ipv4.ip_forward" or "") == "1"
  && lib.hasInfix ''iifname "br0" oifname { "enp3s0", "enp4s0" } masquerade'' natLan
  && lib.hasInfix ''oifname { "enp3s0", "enp4s0" } ip6 saddr fd00:cafe:1::/64 masquerade'' nat66
) "mireo: NAT must be nftables nat-lan/nat66 covering both WAN names, ipv4 forwarding on";
assert lib.assertMsg (
  (wan.dhcpPrefixDelegationConfig.UplinkInterface or "") == ":self"
  && !((br0.dhcpPrefixDelegationConfig or { }) ? UplinkInterface)
) "mireo: PD uplink must be :self on WAN and unset (:auto) on br0 — no pinned interface name";
pkgs.runCommand "mireo-network-check" { } ''
  touch "$out"
''
