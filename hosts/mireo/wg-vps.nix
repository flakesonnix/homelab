# WireGuard point-to-point link to the gelbetasse VPS (replaces the
# Tailscale backbone for mireo<->VPS: Caddy reverse proxies reach this
# host as mireo.tail8513b8.ts.net via the VPS /etc/hosts entry mapping
# the name to 10.99.0.1, Knot AXFR/NOTIFY ride the same tunnel). mireo
# initiates (PersistentKeepalive) because it sits behind FritzBox NAT;
# the VPS listens on UDP 51820 (provider firewall must allow it).
# Private key: generated on mireo at ~/.wireguard/wg-vps.key (not in
# git; move to sops later). VPS side: /etc/wireguard/wg-vps.conf.
{ ... }:
{
  networking.wireguard.interfaces.wg-vps = {
    ips = [
      "10.99.0.1/24"
      "fd00:cafe:99::1/64"
    ];
    privateKeyFile = "/home/lucy/.wireguard/wg-vps.key";
    peers = [
      {
        publicKey = "6UeqHWTHqz/IdmSxwffktueOZgBCT4wJysCpltRmzG0=";
        allowedIps = [
          "10.99.0.2/32"
          "fd00:cafe:99::2/128"
        ];
        endpoint = "77.68.49.160:51820";
        persistentKeepalive = 25;
      }
    ];
  };
}
