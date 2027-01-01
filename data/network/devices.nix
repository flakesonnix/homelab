# Network devices inventory.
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
      # Names pinned by MAC in systemd .link files (settings.nix).
      interfaces = [
        "br0"
        "wan0"
        "lan0"
        "lan1"
        "lan2"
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
  # data/hosts/mireo/settings.nix, so "which IP has which hostname" is
  # answerable.
  addresses =
    let
      vmIps = import ../../hosts/mireo/vm-ips.nix;
      aliases = {
        mireo = "10.8.0.1";
        # TLS terminates on the host, not on the .31/.28/.20 guests.
        fxsync = "10.8.0.1";
        music = "10.8.0.1";
        ntfy = vmIps.matrix;
        # status.* is the host Caddy redirect vhost, not the kuma guest.
        status = "10.8.0.1";
        # NOTE: the old ff-bb Freifunk reservation (10.8.0.193) is not
        # currently deployed, so it is deliberately not inventoried.
      };
      web = import ./sso-web.nix;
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
