# Static LAN VPN exit(s): tunnels declared in Nix and started by systemd
# (wg-quick units) at boot. Currently just the default NL exit, keeping
# the legacy interface/dir names (wg-lan, /var/lib/mullvad-lan) so the
# already-registered key survives.
#
# Every other Mullvad country lives in lan-vpn-relays.nix: configs are
# provisioned at boot by mullvad-wg.nix but the tunnels stay down until
# lan-vpn.py starts them on demand when a device selects that country.
# Both lists merge (static first, then relays) into the full catalog
# handed to lan-vpn.py as LAN_VPN_EXITS JSON. Mark scheme for the whole
# catalog: exit at index i uses mark (i+1)<<24, mask 0xff000000 (bits
# 24-31, clear of Tailscale's reserved 0x00ff0000 mask).
[
  {
    id = "nl";
    label = "Niederlande";
    city = "Amsterdam";
    flag = "🇳🇱";
    relayPrefix = "nl-ams-wg-";
    iface = "wg-lan";
    dir = "/var/lib/mullvad-lan";
    confUnit = "mullvad-lan-conf";
    table = 808;
    mark = "0x01000000";
    static = true;
    default = true;
  }
]
