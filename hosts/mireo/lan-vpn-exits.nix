# Per-device Mullvad exit countries for the LAN VPN (lan-vpn.nix).
#
# Single source consumed by BOTH
#   * mullvad-wg.nix  — provisions one WireGuard tunnel per exit
#     (own key/config under `dir`, first relay whose hostname starts
#     with `relayPrefix`, routing `table` in the generated wg.conf)
#   * lan-vpn.nix     — nft sets (vpn_<id>), fwmark policy rules and
#     the UI catalog handed to lan-vpn.py as LAN_VPN_EXITS JSON.
#
# Marks use one disjoint bit per exit (0x10000000/0x20000000/0x40000000)
# so ip-rule fwmark matching can never confuse two exits; all stay
# outside Tailscale's reserved 0x00ff0000 mask. The default exit keeps
# the legacy interface/dir names (wg-lan, /var/lib/mullvad-lan) so the
# already-registered key survives the split.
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
    mark = "0x10000000";
    default = true;
  }
  {
    id = "de";
    label = "Deutschland";
    city = "Frankfurt";
    flag = "🇩🇪";
    relayPrefix = "de-fra-wg-";
    iface = "wg-lan-de";
    dir = "/var/lib/mullvad-lan-de";
    confUnit = "mullvad-lan-de-conf";
    table = 809;
    mark = "0x20000000";
    default = false;
  }
  {
    id = "se";
    label = "Schweden";
    city = "Stockholm";
    flag = "🇸🇪";
    relayPrefix = "se-sto-wg-";
    iface = "wg-lan-se";
    dir = "/var/lib/mullvad-lan-se";
    confUnit = "mullvad-lan-se-conf";
    table = 810;
    mark = "0x40000000";
    default = false;
  }
]
