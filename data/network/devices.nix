# Network devices for NetBox/LibreNMS inventory.
# Single source of truth for physical/VM infrastructure.
{ lib }:
let
  inherit (lib) types mkOption;
in
{
  devices = {
    mireo = {
      name = "mireo";
      site = "lan";
      role = "router";
      manufacturer = "Mini-PC";
      model = "4-port NIC";
      interfaces = [
        "br0"
        "enp4s0"
        "enp9s0"
        "enp3s0f0"
        "enp3s0f1"
      ];
      addresses = [ "10.8.0.1" ];
      tags = [
        "infrastructure"
        "router"
        "gateway"
      ];
      snmpCommunity = null;
    };
    p53 = {
      name = "p53";
      site = "lan";
      role = "client";
      manufacturer = "ThinkPad";
      model = "P53";
      interfaces = [
        "wlan0"
        "eth0"
      ];
      addresses = [ ];
      tags = [ "workstation" ];
      snmpCommunity = null;
    };
  };

  # Every reserved LAN address, generated from the same single source of
  # truth as dnsmasq (hosts/mireo/vm-ips.nix) plus the aliases declared in
  # data/hosts/mireo/settings.nix. The reconcile units in
  # modules/nixos/{netbox,librenms}.nix turn these into NetBox IPAM records
  # and LibreNMS devices, so "which IP has which hostname" is answerable.
  addresses =
    let
      vmIps = import ../../hosts/mireo/vm-ips.nix;
      aliases = {
        mireo = "10.8.0.1";
        # TLS terminates on the host, not on the .31/.28/.20 guests.
        fxsync = "10.8.0.1";
        music = "10.8.0.1";
        ntfy = vmIps.matrix;
        registry = vmIps.attic;
        status = vmIps.uptime-kuma;
        # NOTE: the old ff-bb Freifunk reservation (10.8.0.193) is not
        # currently deployed, so it is deliberately not inventoried.
      };
      web = import ./ldap-web.nix;
      loginHosts = lib.genAttrs (map (host: lib.removeSuffix ".home.arpa" host) (
        lib.attrNames (web.gateway // web.native)
      )) (_: "10.8.0.1");
      hosts = vmIps // aliases // loginHosts;
    in
    lib.mapAttrs (name: ip: {
      name = "${name}.home.arpa";
      dns_name = "${name}.home.arpa";
      address = "${ip}/24";
      inherit ip;
    }) hosts;
}
