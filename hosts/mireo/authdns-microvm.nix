# Authoritative DNS primary (microVM on br0, Knot): serves lucy's public
# zones from ./authdns-zones (imported from live DNS 2026-12-31). The
# gelbetasse VPS runs the matching secondary (hosts/gelbetasse/knot.conf,
# AXFR over Tailscale) and serves publicly if mireo is down — SOA expire
# (30d in the zone files) bounds that fallback.
#
# Cutover (NOT done by deploying this): per registrar replace the NS set
# with ns1/ns2.gelbetasse.org + glue (ns1 A/AAAA = VPS 77.68.49.160 /
# 2a00:da00:f45e:d900::1; ns2 A/AAAA = FritzBox/mireo, see the gelbetasse
# zone file), open FritzBox Freigaben for 53/tcp+udp -> .25 (host DNATs
# to this guest, see settings.nix), remove the db210.org DS record at
# Njalla, and diff every zone against the registrar export first
# (INWX API / Cloudflare / Njalla) — enumeration may miss records.
# LAN resolution is untouched: dnsmasq (host) + AdGuard (.30) keep
# serving .home.arpa.
{ ... }:
let
  vmIps = import ./vm-ips.nix;
  zones = [
    "bici.casa"
    "cuddles.jetzt"
    "helianthus.jetzt"
    "nix2twink.gay"
    "radmobil.casa"
    "mrtuxa.tech"
    "gelbetasse.org"
    "db210.org"
  ];
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "authdns";
      ip = vmIps.authdns;
      mem = 256;
      vcpu = 1;
      tcpPorts = [
        22
        53
      ];
      udpPorts = [ 53 ];
      config = {
        imports = [
          (import ../../modules/nixos/dns-authoritative.nix)
        ];
        lucy.services.authdns = {
          enable = true;
          inherit zones;
          # gelbetasse VPS, Tailscale IP (AXFR + NOTIFY over tailnet;
          # host DNAT in settings.nix maps tailscale0:53 here).
          secondaries = [ "100.112.227.34@53" ];
        };
        environment.etc = builtins.listToAttrs (
          map (z: {
            name = "knot/zones/${z}.zone";
            value.source = ./authdns-zones/${z}.zone;
          }) zones
        );
      };
    })
  ];
}
