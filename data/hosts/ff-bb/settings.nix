# ff-bb — Freifunk Berlin node "ff-bb" (physical box at 10.8.0.193,
# MAC 44:d4:37:8b:d8:69, DHCP reservation in data/hosts/mireo/settings.nix).
#
# This is the *data* for lucy's custom Falter firmware
# (pkgs/ff-bb-firmware): `nix run .#ff-bb-build` renders it into an
# OpenWrt ImageBuilder overlay (uci-defaults + boot-time reconcile) and
# builds a factory/sysupgrade image. No wizard clicks on the device.
#
# Fields left `null` are not-yet-known facts, NOT defaults: the image
# build refuses to run while target/profile or the Freifunk IP
# allocation are missing (invented mesh IPs would collide in
# 10.0.0.0/8). Fill them from the device itself once it is back on
# the LAN (`ssh root@10.8.0.193`: /tmp/sysinfo/model, `uci show
# wireless network dhcp olsrd ffwizard`) or from the allocation mail
# from https://config.berlin.freifunk.net (mesh IPs + client CIDR).
{ lib }:
{
  hostname = "ff-bb";

  # Hardware: OpenWrt target + ImageBuilder profile of the exact box
  # (label / `cat /tmp/sysinfo/model` on the device). Wrong profile =
  # brick, so this stays null until read off the real hardware.
  # Only Inteno model in OpenWrt 25.12 is inteno_xg6846 (bmips/bcm6328).
  target = null; # e.g. "bmips/bcm6328"
  profile = null; # e.g. "inteno_xg6846"

  # Falter 1.6.0 == OpenWrt 25.12.7 (falter-builter version mapping).
  falterVersion = "1.6.0";
  openwrtRelease = "25.12.7";
  variant = "tunneldigger"; # tunneldigger | notunnel (image flavour)

  # Freifunk Berlin IP allocation (config.berlin.freifunk.net).
  # meshIp per band: node IP in 10.0.0.0/8 (/32 on the mesh iface).
  # A band with meshIp = null is left alone when NO band is set
  # (wizard bootstrap), and disabled when the other band is set.
  radios = {
    "2g" = {
      channel = 13;
      meshIp = null;
      txpower = null;
    };
    "5g" = {
      channel = 36;
      meshIp = null;
      txpower = null;
    };
  };
  # Client (splash/DHCP) network, CIDR from the allocation,
  # typically a /27 in 10.104.0.0/16. Router takes network+1.
  clientNetwork = null; # e.g. "10.104.1.0/27"

  ssid = "berlin.freifunk.net";

  # Share this node's uplink with the Freifunk net (tunneldigger
  # variant: traffic exits via FF-Berlin gateways, not mireo WAN).
  shareInternet = true;
  bandwidthUpMbps = null;
  bandwidthDownMbps = null;

  nodeName = null; # freifunk.contact nickname (public in map)
  contactName = null;
  contactMail = null;
  location = null;
  latitude = null;
  longitude = null;
  altitude = null;

  # SSH login for root (dropbear authorized_keys, key-only; no root
  # password is baked in — LuCI stays usable after setting one once).
  sshKeys = lib.filter (k: k != "" && !(lib.hasPrefix "#" k)) (
    lib.splitString "\n" (builtins.readFile ../../../keys/lucy_servers.pub)
  );
}
