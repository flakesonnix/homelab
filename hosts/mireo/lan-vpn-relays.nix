# All Mullvad WireGuard relay locations for per-device LAN VPN exits.
#
# Generated from https://api.mullvad.net/public/relays/wireguard/v1/
# (first relay hostname per city). Regenerate when Mullvad adds cities:
# id = <cc>-<city>, relayPrefix = first hostname minus its number.
# Table/mark are allocated sequentially: table 820+i, mark (i+2)<<24
# (full-catalog index incl. the static NL exit at index 0, mark
# 0x01000000; bits 24-31 stay clear of Tailscale's 0x00ff0000 mask).
# Consumed by mullvad-wg.nix (config provisioning, tunnels NOT started
# at boot) and lan-vpn.nix (UI catalog via LAN_VPN_EXITS). lan-vpn.py
# starts a tunnel on demand when a device selects its country.
[
  {
    id = "de-ber";
    cc = "de";
    country = "Germany";
    city = "Berlin";
    flag = "🇩🇪";
    relayPrefix = "de-ber-wg-";
    iface = "wg-lan-de-ber";
    dir = "/var/lib/mullvad-lan-de-ber";
    confUnit = "mullvad-lan-de-ber-conf";
    table = 820;
    mark = "0x02000000";
    static = false;
    default = false;
  }
  {
    id = "de-dus";
    cc = "de";
    country = "Germany";
    city = "Dusseldorf";
    flag = "🇩🇪";
    relayPrefix = "de-dus-wg-";
    iface = "wg-lan-de-dus";
    dir = "/var/lib/mullvad-lan-de-dus";
    confUnit = "mullvad-lan-de-dus-conf";
    table = 821;
    mark = "0x03000000";
    static = false;
    default = false;
  }
  {
    id = "de-fra";
    cc = "de";
    country = "Germany";
    city = "Frankfurt";
    flag = "🇩🇪";
    relayPrefix = "de-fra-wg-";
    iface = "wg-lan-de-fra";
    dir = "/var/lib/mullvad-lan-de-fra";
    confUnit = "mullvad-lan-de-fra-conf";
    table = 822;
    mark = "0x04000000";
    static = false;
    default = false;
  }
  {
    id = "ch-zrh";
    cc = "ch";
    country = "Switzerland";
    city = "Zurich";
    flag = "🇨🇭";
    relayPrefix = "ch-zrh-wg-";
    iface = "wg-lan-ch-zrh";
    dir = "/var/lib/mullvad-lan-ch-zrh";
    confUnit = "mullvad-lan-ch-zrh-conf";
    table = 823;
    mark = "0x05000000";
    static = false;
    default = false;
  }
  {
    id = "se-got";
    cc = "se";
    country = "Sweden";
    city = "Gothenburg";
    flag = "🇸🇪";
    relayPrefix = "se-got-wg-";
    iface = "wg-lan-se-got";
    dir = "/var/lib/mullvad-lan-se-got";
    confUnit = "mullvad-lan-se-got-conf";
    table = 824;
    mark = "0x06000000";
    static = false;
    default = false;
  }
  {
    id = "se-mma";
    cc = "se";
    country = "Sweden";
    city = "Malmö";
    flag = "🇸🇪";
    relayPrefix = "se-mma-wg-";
    iface = "wg-lan-se-mma";
    dir = "/var/lib/mullvad-lan-se-mma";
    confUnit = "mullvad-lan-se-mma-conf";
    table = 825;
    mark = "0x07000000";
    static = false;
    default = false;
  }
  {
    id = "se-sto";
    cc = "se";
    country = "Sweden";
    city = "Stockholm";
    flag = "🇸🇪";
    relayPrefix = "se-sto-wg-";
    iface = "wg-lan-se-sto";
    dir = "/var/lib/mullvad-lan-se-sto";
    confUnit = "mullvad-lan-se-sto-conf";
    table = 826;
    mark = "0x08000000";
    static = false;
    default = false;
  }
  {
    id = "fr-bod";
    cc = "fr";
    country = "France";
    city = "Bordeaux";
    flag = "🇫🇷";
    relayPrefix = "fr-bod-wg-";
    iface = "wg-lan-fr-bod";
    dir = "/var/lib/mullvad-lan-fr-bod";
    confUnit = "mullvad-lan-fr-bod-conf";
    table = 827;
    mark = "0x09000000";
    static = false;
    default = false;
  }
  {
    id = "fr-mrs";
    cc = "fr";
    country = "France";
    city = "Marseille";
    flag = "🇫🇷";
    relayPrefix = "fr-mrs-wg-";
    iface = "wg-lan-fr-mrs";
    dir = "/var/lib/mullvad-lan-fr-mrs";
    confUnit = "mullvad-lan-fr-mrs-conf";
    table = 828;
    mark = "0x0a000000";
    static = false;
    default = false;
  }
  {
    id = "fr-par";
    cc = "fr";
    country = "France";
    city = "Paris";
    flag = "🇫🇷";
    relayPrefix = "fr-par-wg-";
    iface = "wg-lan-fr-par";
    dir = "/var/lib/mullvad-lan-fr-par";
    confUnit = "mullvad-lan-fr-par-conf";
    table = 829;
    mark = "0x0b000000";
    static = false;
    default = false;
  }
  {
    id = "be-bru";
    cc = "be";
    country = "Belgium";
    city = "Brussels";
    flag = "🇧🇪";
    relayPrefix = "be-bru-wg-";
    iface = "wg-lan-be-bru";
    dir = "/var/lib/mullvad-lan-be-bru";
    confUnit = "mullvad-lan-be-bru-conf";
    table = 830;
    mark = "0x0c000000";
    static = false;
    default = false;
  }
  {
    id = "at-vie";
    cc = "at";
    country = "Austria";
    city = "Vienna";
    flag = "🇦🇹";
    relayPrefix = "at-vie-wg-";
    iface = "wg-lan-at-vie";
    dir = "/var/lib/mullvad-lan-at-vie";
    confUnit = "mullvad-lan-at-vie-conf";
    table = 831;
    mark = "0x0d000000";
    static = false;
    default = false;
  }
  {
    id = "dk-cph";
    cc = "dk";
    country = "Denmark";
    city = "Copenhagen";
    flag = "🇩🇰";
    relayPrefix = "dk-cph-wg-";
    iface = "wg-lan-dk-cph";
    dir = "/var/lib/mullvad-lan-dk-cph";
    confUnit = "mullvad-lan-dk-cph-conf";
    table = 832;
    mark = "0x0e000000";
    static = false;
    default = false;
  }
  {
    id = "fi-hel";
    cc = "fi";
    country = "Finland";
    city = "Helsinki";
    flag = "🇫🇮";
    relayPrefix = "fi-hel-wg-";
    iface = "wg-lan-fi-hel";
    dir = "/var/lib/mullvad-lan-fi-hel";
    confUnit = "mullvad-lan-fi-hel-conf";
    table = 833;
    mark = "0x0f000000";
    static = false;
    default = false;
  }
  {
    id = "no-osl";
    cc = "no";
    country = "Norway";
    city = "Oslo";
    flag = "🇳🇴";
    relayPrefix = "no-osl-wg-";
    iface = "wg-lan-no-osl";
    dir = "/var/lib/mullvad-lan-no-osl";
    confUnit = "mullvad-lan-no-osl-conf";
    table = 834;
    mark = "0x10000000";
    static = false;
    default = false;
  }
  {
    id = "no-svg";
    cc = "no";
    country = "Norway";
    city = "Stavanger";
    flag = "🇳🇴";
    relayPrefix = "no-svg-wg-";
    iface = "wg-lan-no-svg";
    dir = "/var/lib/mullvad-lan-no-svg";
    confUnit = "mullvad-lan-no-svg-conf";
    table = 835;
    mark = "0x11000000";
    static = false;
    default = false;
  }
  {
    id = "pl-waw";
    cc = "pl";
    country = "Poland";
    city = "Warsaw";
    flag = "🇵🇱";
    relayPrefix = "pl-waw-wg-";
    iface = "wg-lan-pl-waw";
    dir = "/var/lib/mullvad-lan-pl-waw";
    confUnit = "mullvad-lan-pl-waw-conf";
    table = 836;
    mark = "0x12000000";
    static = false;
    default = false;
  }
  {
    id = "es-bcn";
    cc = "es";
    country = "Spain";
    city = "Barcelona";
    flag = "🇪🇸";
    relayPrefix = "es-bcn-wg-";
    iface = "wg-lan-es-bcn";
    dir = "/var/lib/mullvad-lan-es-bcn";
    confUnit = "mullvad-lan-es-bcn-conf";
    table = 837;
    mark = "0x13000000";
    static = false;
    default = false;
  }
  {
    id = "es-mad";
    cc = "es";
    country = "Spain";
    city = "Madrid";
    flag = "🇪🇸";
    relayPrefix = "es-mad-wg-";
    iface = "wg-lan-es-mad";
    dir = "/var/lib/mullvad-lan-es-mad";
    confUnit = "mullvad-lan-es-mad-conf";
    table = 838;
    mark = "0x14000000";
    static = false;
    default = false;
  }
  {
    id = "es-vlc";
    cc = "es";
    country = "Spain";
    city = "Valencia";
    flag = "🇪🇸";
    relayPrefix = "es-vlc-wg-";
    iface = "wg-lan-es-vlc";
    dir = "/var/lib/mullvad-lan-es-vlc";
    confUnit = "mullvad-lan-es-vlc-conf";
    table = 839;
    mark = "0x15000000";
    static = false;
    default = false;
  }
  {
    id = "gb-glw";
    cc = "gb";
    country = "UK";
    city = "Glasgow";
    flag = "🇬🇧";
    relayPrefix = "gb-glw-wg-";
    iface = "wg-lan-gb-glw";
    dir = "/var/lib/mullvad-lan-gb-glw";
    confUnit = "mullvad-lan-gb-glw-conf";
    table = 840;
    mark = "0x16000000";
    static = false;
    default = false;
  }
  {
    id = "gb-lon";
    cc = "gb";
    country = "UK";
    city = "London";
    flag = "🇬🇧";
    relayPrefix = "gb-lon-wg-";
    iface = "wg-lan-gb-lon";
    dir = "/var/lib/mullvad-lan-gb-lon";
    confUnit = "mullvad-lan-gb-lon-conf";
    table = 841;
    mark = "0x17000000";
    static = false;
    default = false;
  }
  {
    id = "gb-mnc";
    cc = "gb";
    country = "UK";
    city = "Manchester";
    flag = "🇬🇧";
    relayPrefix = "gb-mnc-wg-";
    iface = "wg-lan-gb-mnc";
    dir = "/var/lib/mullvad-lan-gb-mnc";
    confUnit = "mullvad-lan-gb-mnc-conf";
    table = 842;
    mark = "0x18000000";
    static = false;
    default = false;
  }
  {
    id = "ie-dub";
    cc = "ie";
    country = "Ireland";
    city = "Dublin";
    flag = "🇮🇪";
    relayPrefix = "ie-dub-wg-";
    iface = "wg-lan-ie-dub";
    dir = "/var/lib/mullvad-lan-ie-dub";
    confUnit = "mullvad-lan-ie-dub-conf";
    table = 843;
    mark = "0x19000000";
    static = false;
    default = false;
  }
  {
    id = "it-mil";
    cc = "it";
    country = "Italy";
    city = "Milan";
    flag = "🇮🇹";
    relayPrefix = "it-mil-wg-";
    iface = "wg-lan-it-mil";
    dir = "/var/lib/mullvad-lan-it-mil";
    confUnit = "mullvad-lan-it-mil-conf";
    table = 844;
    mark = "0x1a000000";
    static = false;
    default = false;
  }
  {
    id = "it-pmo";
    cc = "it";
    country = "Italy";
    city = "Palermo";
    flag = "🇮🇹";
    relayPrefix = "it-pmo-wg-";
    iface = "wg-lan-it-pmo";
    dir = "/var/lib/mullvad-lan-it-pmo";
    confUnit = "mullvad-lan-it-pmo-conf";
    table = 845;
    mark = "0x1b000000";
    static = false;
    default = false;
  }
  {
    id = "cz-prg";
    cc = "cz";
    country = "Czech Republic";
    city = "Prague";
    flag = "🇨🇿";
    relayPrefix = "cz-prg-wg-";
    iface = "wg-lan-cz-prg";
    dir = "/var/lib/mullvad-lan-cz-prg";
    confUnit = "mullvad-lan-cz-prg-conf";
    table = 846;
    mark = "0x1c000000";
    static = false;
    default = false;
  }
  {
    id = "hu-bud";
    cc = "hu";
    country = "Hungary";
    city = "Budapest";
    flag = "🇭🇺";
    relayPrefix = "hu-bud-wg-";
    iface = "wg-lan-hu-bud";
    dir = "/var/lib/mullvad-lan-hu-bud";
    confUnit = "mullvad-lan-hu-bud-conf";
    table = 847;
    mark = "0x1d000000";
    static = false;
    default = false;
  }
  {
    id = "pt-lis";
    cc = "pt";
    country = "Portugal";
    city = "Lisbon";
    flag = "🇵🇹";
    relayPrefix = "pt-lis-wg-";
    iface = "wg-lan-pt-lis";
    dir = "/var/lib/mullvad-lan-pt-lis";
    confUnit = "mullvad-lan-pt-lis-conf";
    table = 848;
    mark = "0x1e000000";
    static = false;
    default = false;
  }
  {
    id = "gr-ath";
    cc = "gr";
    country = "Greece";
    city = "Athens";
    flag = "🇬🇷";
    relayPrefix = "gr-ath-wg-";
    iface = "wg-lan-gr-ath";
    dir = "/var/lib/mullvad-lan-gr-ath";
    confUnit = "mullvad-lan-gr-ath-conf";
    table = 849;
    mark = "0x1f000000";
    static = false;
    default = false;
  }
  {
    id = "hr-zag";
    cc = "hr";
    country = "Croatia";
    city = "Zagreb";
    flag = "🇭🇷";
    relayPrefix = "hr-zag-wg-";
    iface = "wg-lan-hr-zag";
    dir = "/var/lib/mullvad-lan-hr-zag";
    confUnit = "mullvad-lan-hr-zag-conf";
    table = 850;
    mark = "0x20000000";
    static = false;
    default = false;
  }
  {
    id = "si-lju";
    cc = "si";
    country = "Slovenia";
    city = "Ljubljana";
    flag = "🇸🇮";
    relayPrefix = "si-lju-wg-";
    iface = "wg-lan-si-lju";
    dir = "/var/lib/mullvad-lan-si-lju";
    confUnit = "mullvad-lan-si-lju-conf";
    table = 851;
    mark = "0x21000000";
    static = false;
    default = false;
  }
  {
    id = "sk-bts";
    cc = "sk";
    country = "Slovakia";
    city = "Bratislava";
    flag = "🇸🇰";
    relayPrefix = "sk-bts-wg-";
    iface = "wg-lan-sk-bts";
    dir = "/var/lib/mullvad-lan-sk-bts";
    confUnit = "mullvad-lan-sk-bts-conf";
    table = 852;
    mark = "0x22000000";
    static = false;
    default = false;
  }
  {
    id = "ee-tll";
    cc = "ee";
    country = "Estonia";
    city = "Tallinn";
    flag = "🇪🇪";
    relayPrefix = "ee-tll-wg-";
    iface = "wg-lan-ee-tll";
    dir = "/var/lib/mullvad-lan-ee-tll";
    confUnit = "mullvad-lan-ee-tll-conf";
    table = 853;
    mark = "0x23000000";
    static = false;
    default = false;
  }
  {
    id = "ro-buh";
    cc = "ro";
    country = "Romania";
    city = "Bucharest";
    flag = "🇷🇴";
    relayPrefix = "ro-buh-wg-";
    iface = "wg-lan-ro-buh";
    dir = "/var/lib/mullvad-lan-ro-buh";
    confUnit = "mullvad-lan-ro-buh-conf";
    table = 854;
    mark = "0x24000000";
    static = false;
    default = false;
  }
  {
    id = "bg-sof";
    cc = "bg";
    country = "Bulgaria";
    city = "Sofia";
    flag = "🇧🇬";
    relayPrefix = "bg-sof-wg-";
    iface = "wg-lan-bg-sof";
    dir = "/var/lib/mullvad-lan-bg-sof";
    confUnit = "mullvad-lan-bg-sof-conf";
    table = 855;
    mark = "0x25000000";
    static = false;
    default = false;
  }
  {
    id = "rs-beg";
    cc = "rs";
    country = "Serbia";
    city = "Belgrade";
    flag = "🇷🇸";
    relayPrefix = "rs-beg-wg-";
    iface = "wg-lan-rs-beg";
    dir = "/var/lib/mullvad-lan-rs-beg";
    confUnit = "mullvad-lan-rs-beg-conf";
    table = 856;
    mark = "0x26000000";
    static = false;
    default = false;
  }
  {
    id = "al-tia";
    cc = "al";
    country = "Albania";
    city = "Tirana";
    flag = "🇦🇱";
    relayPrefix = "al-tia-wg-";
    iface = "wg-lan-al-tia";
    dir = "/var/lib/mullvad-lan-al-tia";
    confUnit = "mullvad-lan-al-tia-conf";
    table = 857;
    mark = "0x27000000";
    static = false;
    default = false;
  }
  {
    id = "tr-ist";
    cc = "tr";
    country = "Turkey";
    city = "Istanbul";
    flag = "🇹🇷";
    relayPrefix = "tr-ist-wg-";
    iface = "wg-lan-tr-ist";
    dir = "/var/lib/mullvad-lan-tr-ist";
    confUnit = "mullvad-lan-tr-ist-conf";
    table = 858;
    mark = "0x28000000";
    static = false;
    default = false;
  }
  {
    id = "ar-bue";
    cc = "ar";
    country = "Argentina";
    city = "Buenos Aires";
    flag = "🇦🇷";
    relayPrefix = "ar-bue-wg-";
    iface = "wg-lan-ar-bue";
    dir = "/var/lib/mullvad-lan-ar-bue";
    confUnit = "mullvad-lan-ar-bue-conf";
    table = 859;
    mark = "0x29000000";
    static = false;
    default = false;
  }
  {
    id = "au-adl";
    cc = "au";
    country = "Australia";
    city = "Adelaide";
    flag = "🇦🇺";
    relayPrefix = "au-adl-wg-";
    iface = "wg-lan-au-adl";
    dir = "/var/lib/mullvad-lan-au-adl";
    confUnit = "mullvad-lan-au-adl-conf";
    table = 860;
    mark = "0x2a000000";
    static = false;
    default = false;
  }
  {
    id = "au-bne";
    cc = "au";
    country = "Australia";
    city = "Brisbane";
    flag = "🇦🇺";
    relayPrefix = "au-bne-wg-";
    iface = "wg-lan-au-bne";
    dir = "/var/lib/mullvad-lan-au-bne";
    confUnit = "mullvad-lan-au-bne-conf";
    table = 861;
    mark = "0x2b000000";
    static = false;
    default = false;
  }
  {
    id = "au-mel";
    cc = "au";
    country = "Australia";
    city = "Melbourne";
    flag = "🇦🇺";
    relayPrefix = "au-mel-wg-";
    iface = "wg-lan-au-mel";
    dir = "/var/lib/mullvad-lan-au-mel";
    confUnit = "mullvad-lan-au-mel-conf";
    table = 862;
    mark = "0x2c000000";
    static = false;
    default = false;
  }
  {
    id = "au-per";
    cc = "au";
    country = "Australia";
    city = "Perth";
    flag = "🇦🇺";
    relayPrefix = "au-per-wg-";
    iface = "wg-lan-au-per";
    dir = "/var/lib/mullvad-lan-au-per";
    confUnit = "mullvad-lan-au-per-conf";
    table = 863;
    mark = "0x2d000000";
    static = false;
    default = false;
  }
  {
    id = "au-syd";
    cc = "au";
    country = "Australia";
    city = "Sydney";
    flag = "🇦🇺";
    relayPrefix = "au-syd-wg-";
    iface = "wg-lan-au-syd";
    dir = "/var/lib/mullvad-lan-au-syd";
    confUnit = "mullvad-lan-au-syd-conf";
    table = 864;
    mark = "0x2e000000";
    static = false;
    default = false;
  }
  {
    id = "br-for";
    cc = "br";
    country = "Brazil";
    city = "Fortaleza";
    flag = "🇧🇷";
    relayPrefix = "br-for-wg-";
    iface = "wg-lan-br-for";
    dir = "/var/lib/mullvad-lan-br-for";
    confUnit = "mullvad-lan-br-for-conf";
    table = 865;
    mark = "0x2f000000";
    static = false;
    default = false;
  }
  {
    id = "br-sao";
    cc = "br";
    country = "Brazil";
    city = "Sao Paulo";
    flag = "🇧🇷";
    relayPrefix = "br-sao-wg-";
    iface = "wg-lan-br-sao";
    dir = "/var/lib/mullvad-lan-br-sao";
    confUnit = "mullvad-lan-br-sao-conf";
    table = 866;
    mark = "0x30000000";
    static = false;
    default = false;
  }
  {
    id = "ca-mtr";
    cc = "ca";
    country = "Canada";
    city = "Montreal";
    flag = "🇨🇦";
    relayPrefix = "ca-mtr-wg-";
    iface = "wg-lan-ca-mtr";
    dir = "/var/lib/mullvad-lan-ca-mtr";
    confUnit = "mullvad-lan-ca-mtr-conf";
    table = 867;
    mark = "0x31000000";
    static = false;
    default = false;
  }
  {
    id = "ca-tor";
    cc = "ca";
    country = "Canada";
    city = "Toronto";
    flag = "🇨🇦";
    relayPrefix = "ca-tor-wg-";
    iface = "wg-lan-ca-tor";
    dir = "/var/lib/mullvad-lan-ca-tor";
    confUnit = "mullvad-lan-ca-tor-conf";
    table = 868;
    mark = "0x32000000";
    static = false;
    default = false;
  }
  {
    id = "ca-van";
    cc = "ca";
    country = "Canada";
    city = "Vancouver";
    flag = "🇨🇦";
    relayPrefix = "ca-van-wg-";
    iface = "wg-lan-ca-van";
    dir = "/var/lib/mullvad-lan-ca-van";
    confUnit = "mullvad-lan-ca-van-conf";
    table = 869;
    mark = "0x33000000";
    static = false;
    default = false;
  }
  {
    id = "ca-yyc";
    cc = "ca";
    country = "Canada";
    city = "Calgary";
    flag = "🇨🇦";
    relayPrefix = "ca-yyc-wg-";
    iface = "wg-lan-ca-yyc";
    dir = "/var/lib/mullvad-lan-ca-yyc";
    confUnit = "mullvad-lan-ca-yyc-conf";
    table = 870;
    mark = "0x34000000";
    static = false;
    default = false;
  }
  {
    id = "cl-scl";
    cc = "cl";
    country = "Chile";
    city = "Santiago";
    flag = "🇨🇱";
    relayPrefix = "cl-scl-wg-";
    iface = "wg-lan-cl-scl";
    dir = "/var/lib/mullvad-lan-cl-scl";
    confUnit = "mullvad-lan-cl-scl-conf";
    table = 871;
    mark = "0x35000000";
    static = false;
    default = false;
  }
  {
    id = "co-bog";
    cc = "co";
    country = "Colombia";
    city = "Bogota";
    flag = "🇨🇴";
    relayPrefix = "co-bog-wg-";
    iface = "wg-lan-co-bog";
    dir = "/var/lib/mullvad-lan-co-bog";
    confUnit = "mullvad-lan-co-bog-conf";
    table = 872;
    mark = "0x36000000";
    static = false;
    default = false;
  }
  {
    id = "hk-hkg";
    cc = "hk";
    country = "Hong Kong";
    city = "Hong Kong";
    flag = "🇭🇰";
    relayPrefix = "hk-hkg-wg-";
    iface = "wg-lan-hk-hkg";
    dir = "/var/lib/mullvad-lan-hk-hkg";
    confUnit = "mullvad-lan-hk-hkg-conf";
    table = 873;
    mark = "0x37000000";
    static = false;
    default = false;
  }
  {
    id = "id-jpu";
    cc = "id";
    country = "Indonesia";
    city = "Jakarta";
    flag = "🇮🇩";
    relayPrefix = "id-jpu-wg-";
    iface = "wg-lan-id-jpu";
    dir = "/var/lib/mullvad-lan-id-jpu";
    confUnit = "mullvad-lan-id-jpu-conf";
    table = 874;
    mark = "0x38000000";
    static = false;
    default = false;
  }
  {
    id = "il-tlv";
    cc = "il";
    country = "Israel";
    city = "Tel Aviv";
    flag = "🇮🇱";
    relayPrefix = "il-tlv-wg-";
    iface = "wg-lan-il-tlv";
    dir = "/var/lib/mullvad-lan-il-tlv";
    confUnit = "mullvad-lan-il-tlv-conf";
    table = 875;
    mark = "0x39000000";
    static = false;
    default = false;
  }
  {
    id = "jp-osa";
    cc = "jp";
    country = "Japan";
    city = "Osaka";
    flag = "🇯🇵";
    relayPrefix = "jp-osa-wg-";
    iface = "wg-lan-jp-osa";
    dir = "/var/lib/mullvad-lan-jp-osa";
    confUnit = "mullvad-lan-jp-osa-conf";
    table = 876;
    mark = "0x3a000000";
    static = false;
    default = false;
  }
  {
    id = "jp-tyo";
    cc = "jp";
    country = "Japan";
    city = "Tokyo";
    flag = "🇯🇵";
    relayPrefix = "jp-tyo-wg-";
    iface = "wg-lan-jp-tyo";
    dir = "/var/lib/mullvad-lan-jp-tyo";
    confUnit = "mullvad-lan-jp-tyo-conf";
    table = 877;
    mark = "0x3b000000";
    static = false;
    default = false;
  }
  {
    id = "mx-qro";
    cc = "mx";
    country = "Mexico";
    city = "Queretaro";
    flag = "🇲🇽";
    relayPrefix = "mx-qro-wg-";
    iface = "wg-lan-mx-qro";
    dir = "/var/lib/mullvad-lan-mx-qro";
    confUnit = "mullvad-lan-mx-qro-conf";
    table = 878;
    mark = "0x3c000000";
    static = false;
    default = false;
  }
  {
    id = "my-kul";
    cc = "my";
    country = "Malaysia";
    city = "Kuala Lumpur";
    flag = "🇲🇾";
    relayPrefix = "my-kul-wg-";
    iface = "wg-lan-my-kul";
    dir = "/var/lib/mullvad-lan-my-kul";
    confUnit = "mullvad-lan-my-kul-conf";
    table = 879;
    mark = "0x3d000000";
    static = false;
    default = false;
  }
  {
    id = "ng-los";
    cc = "ng";
    country = "Nigeria";
    city = "Lagos";
    flag = "🇳🇬";
    relayPrefix = "ng-los-wg-";
    iface = "wg-lan-ng-los";
    dir = "/var/lib/mullvad-lan-ng-los";
    confUnit = "mullvad-lan-ng-los-conf";
    table = 880;
    mark = "0x3e000000";
    static = false;
    default = false;
  }
  {
    id = "nz-akl";
    cc = "nz";
    country = "New Zealand";
    city = "Auckland";
    flag = "🇳🇿";
    relayPrefix = "nz-akl-wg-";
    iface = "wg-lan-nz-akl";
    dir = "/var/lib/mullvad-lan-nz-akl";
    confUnit = "mullvad-lan-nz-akl-conf";
    table = 881;
    mark = "0x3f000000";
    static = false;
    default = false;
  }
  {
    id = "pe-lim";
    cc = "pe";
    country = "Peru";
    city = "Lima";
    flag = "🇵🇪";
    relayPrefix = "pe-lim-wg-";
    iface = "wg-lan-pe-lim";
    dir = "/var/lib/mullvad-lan-pe-lim";
    confUnit = "mullvad-lan-pe-lim-conf";
    table = 882;
    mark = "0x40000000";
    static = false;
    default = false;
  }
  {
    id = "ph-mnl";
    cc = "ph";
    country = "Philippines";
    city = "Manila";
    flag = "🇵🇭";
    relayPrefix = "ph-mnl-wg-";
    iface = "wg-lan-ph-mnl";
    dir = "/var/lib/mullvad-lan-ph-mnl";
    confUnit = "mullvad-lan-ph-mnl-conf";
    table = 883;
    mark = "0x41000000";
    static = false;
    default = false;
  }
  {
    id = "sg-sin";
    cc = "sg";
    country = "Singapore";
    city = "Singapore";
    flag = "🇸🇬";
    relayPrefix = "sg-sin-wg-";
    iface = "wg-lan-sg-sin";
    dir = "/var/lib/mullvad-lan-sg-sin";
    confUnit = "mullvad-lan-sg-sin-conf";
    table = 884;
    mark = "0x42000000";
    static = false;
    default = false;
  }
  {
    id = "th-bkk";
    cc = "th";
    country = "Thailand";
    city = "Bangkok";
    flag = "🇹🇭";
    relayPrefix = "th-bkk-wg-";
    iface = "wg-lan-th-bkk";
    dir = "/var/lib/mullvad-lan-th-bkk";
    confUnit = "mullvad-lan-th-bkk-conf";
    table = 885;
    mark = "0x43000000";
    static = false;
    default = false;
  }
  {
    id = "ua-iev";
    cc = "ua";
    country = "Ukraine";
    city = "Kyiv";
    flag = "🇺🇦";
    relayPrefix = "ua-iev-wg-";
    iface = "wg-lan-ua-iev";
    dir = "/var/lib/mullvad-lan-ua-iev";
    confUnit = "mullvad-lan-ua-iev-conf";
    table = 886;
    mark = "0x44000000";
    static = false;
    default = false;
  }
  {
    id = "us-atl";
    cc = "us";
    country = "USA";
    city = "Atlanta, GA";
    flag = "🇺🇸";
    relayPrefix = "us-atl-wg-";
    iface = "wg-lan-us-atl";
    dir = "/var/lib/mullvad-lan-us-atl";
    confUnit = "mullvad-lan-us-atl-conf";
    table = 887;
    mark = "0x45000000";
    static = false;
    default = false;
  }
  {
    id = "us-bos";
    cc = "us";
    country = "USA";
    city = "Boston, MA";
    flag = "🇺🇸";
    relayPrefix = "us-bos-wg-";
    iface = "wg-lan-us-bos";
    dir = "/var/lib/mullvad-lan-us-bos";
    confUnit = "mullvad-lan-us-bos-conf";
    table = 888;
    mark = "0x46000000";
    static = false;
    default = false;
  }
  {
    id = "us-chi";
    cc = "us";
    country = "USA";
    city = "Chicago, IL";
    flag = "🇺🇸";
    relayPrefix = "us-chi-wg-";
    iface = "wg-lan-us-chi";
    dir = "/var/lib/mullvad-lan-us-chi";
    confUnit = "mullvad-lan-us-chi-conf";
    table = 889;
    mark = "0x47000000";
    static = false;
    default = false;
  }
  {
    id = "us-dal";
    cc = "us";
    country = "USA";
    city = "Dallas, TX";
    flag = "🇺🇸";
    relayPrefix = "us-dal-wg-";
    iface = "wg-lan-us-dal";
    dir = "/var/lib/mullvad-lan-us-dal";
    confUnit = "mullvad-lan-us-dal-conf";
    table = 890;
    mark = "0x48000000";
    static = false;
    default = false;
  }
  {
    id = "us-den";
    cc = "us";
    country = "USA";
    city = "Denver, CO";
    flag = "🇺🇸";
    relayPrefix = "us-den-wg-";
    iface = "wg-lan-us-den";
    dir = "/var/lib/mullvad-lan-us-den";
    confUnit = "mullvad-lan-us-den-conf";
    table = 891;
    mark = "0x49000000";
    static = false;
    default = false;
  }
  {
    id = "us-det";
    cc = "us";
    country = "USA";
    city = "Detroit, MI";
    flag = "🇺🇸";
    relayPrefix = "us-det-wg-";
    iface = "wg-lan-us-det";
    dir = "/var/lib/mullvad-lan-us-det";
    confUnit = "mullvad-lan-us-det-conf";
    table = 892;
    mark = "0x4a000000";
    static = false;
    default = false;
  }
  {
    id = "us-hou";
    cc = "us";
    country = "USA";
    city = "Houston, TX";
    flag = "🇺🇸";
    relayPrefix = "us-hou-wg-";
    iface = "wg-lan-us-hou";
    dir = "/var/lib/mullvad-lan-us-hou";
    confUnit = "mullvad-lan-us-hou-conf";
    table = 893;
    mark = "0x4b000000";
    static = false;
    default = false;
  }
  {
    id = "us-lax";
    cc = "us";
    country = "USA";
    city = "Los Angeles, CA";
    flag = "🇺🇸";
    relayPrefix = "us-lax-wg-";
    iface = "wg-lan-us-lax";
    dir = "/var/lib/mullvad-lan-us-lax";
    confUnit = "mullvad-lan-us-lax-conf";
    table = 894;
    mark = "0x4c000000";
    static = false;
    default = false;
  }
  {
    id = "us-mia";
    cc = "us";
    country = "USA";
    city = "Miami, FL";
    flag = "🇺🇸";
    relayPrefix = "us-mia-wg-";
    iface = "wg-lan-us-mia";
    dir = "/var/lib/mullvad-lan-us-mia";
    confUnit = "mullvad-lan-us-mia-conf";
    table = 895;
    mark = "0x4d000000";
    static = false;
    default = false;
  }
  {
    id = "us-mkc";
    cc = "us";
    country = "USA";
    city = "Kansas City, MO";
    flag = "🇺🇸";
    relayPrefix = "us-mkc-wg-";
    iface = "wg-lan-us-mkc";
    dir = "/var/lib/mullvad-lan-us-mkc";
    confUnit = "mullvad-lan-us-mkc-conf";
    table = 896;
    mark = "0x4e000000";
    static = false;
    default = false;
  }
  {
    id = "us-nyc";
    cc = "us";
    country = "USA";
    city = "New York, NY";
    flag = "🇺🇸";
    relayPrefix = "us-nyc-wg-";
    iface = "wg-lan-us-nyc";
    dir = "/var/lib/mullvad-lan-us-nyc";
    confUnit = "mullvad-lan-us-nyc-conf";
    table = 897;
    mark = "0x4f000000";
    static = false;
    default = false;
  }
  {
    id = "us-okc";
    cc = "us";
    country = "USA";
    city = "Oklahoma City, OK";
    flag = "🇺🇸";
    relayPrefix = "us-okc-wg-";
    iface = "wg-lan-us-okc";
    dir = "/var/lib/mullvad-lan-us-okc";
    confUnit = "mullvad-lan-us-okc-conf";
    table = 898;
    mark = "0x50000000";
    static = false;
    default = false;
  }
  {
    id = "us-pdx";
    cc = "us";
    country = "USA";
    city = "Portland, OR";
    flag = "🇺🇸";
    relayPrefix = "us-pdx-wg-";
    iface = "wg-lan-us-pdx";
    dir = "/var/lib/mullvad-lan-us-pdx";
    confUnit = "mullvad-lan-us-pdx-conf";
    table = 899;
    mark = "0x51000000";
    static = false;
    default = false;
  }
  {
    id = "us-phx";
    cc = "us";
    country = "USA";
    city = "Phoenix, AZ";
    flag = "🇺🇸";
    relayPrefix = "us-phx-wg-";
    iface = "wg-lan-us-phx";
    dir = "/var/lib/mullvad-lan-us-phx";
    confUnit = "mullvad-lan-us-phx-conf";
    table = 900;
    mark = "0x52000000";
    static = false;
    default = false;
  }
  {
    id = "us-qas";
    cc = "us";
    country = "USA";
    city = "Ashburn, VA";
    flag = "🇺🇸";
    relayPrefix = "us-qas-wg-";
    iface = "wg-lan-us-qas";
    dir = "/var/lib/mullvad-lan-us-qas";
    confUnit = "mullvad-lan-us-qas-conf";
    table = 901;
    mark = "0x53000000";
    static = false;
    default = false;
  }
  {
    id = "us-rag";
    cc = "us";
    country = "USA";
    city = "Raleigh, NC";
    flag = "🇺🇸";
    relayPrefix = "us-rag-wg-";
    iface = "wg-lan-us-rag";
    dir = "/var/lib/mullvad-lan-us-rag";
    confUnit = "mullvad-lan-us-rag-conf";
    table = 902;
    mark = "0x54000000";
    static = false;
    default = false;
  }
  {
    id = "us-sea";
    cc = "us";
    country = "USA";
    city = "Seattle, WA";
    flag = "🇺🇸";
    relayPrefix = "us-sea-wg-";
    iface = "wg-lan-us-sea";
    dir = "/var/lib/mullvad-lan-us-sea";
    confUnit = "mullvad-lan-us-sea-conf";
    table = 903;
    mark = "0x55000000";
    static = false;
    default = false;
  }
  {
    id = "us-sfo";
    cc = "us";
    country = "USA";
    city = "San Francisco, CA";
    flag = "🇺🇸";
    relayPrefix = "us-sfo-wg-";
    iface = "wg-lan-us-sfo";
    dir = "/var/lib/mullvad-lan-us-sfo";
    confUnit = "mullvad-lan-us-sfo-conf";
    table = 904;
    mark = "0x56000000";
    static = false;
    default = false;
  }
  {
    id = "us-sjc";
    cc = "us";
    country = "USA";
    city = "San Jose, CA";
    flag = "🇺🇸";
    relayPrefix = "us-sjc-wg-";
    iface = "wg-lan-us-sjc";
    dir = "/var/lib/mullvad-lan-us-sjc";
    confUnit = "mullvad-lan-us-sjc-conf";
    table = 905;
    mark = "0x57000000";
    static = false;
    default = false;
  }
  {
    id = "us-slc";
    cc = "us";
    country = "USA";
    city = "Salt Lake City, UT";
    flag = "🇺🇸";
    relayPrefix = "us-slc-wg-";
    iface = "wg-lan-us-slc";
    dir = "/var/lib/mullvad-lan-us-slc";
    confUnit = "mullvad-lan-us-slc-conf";
    table = 906;
    mark = "0x58000000";
    static = false;
    default = false;
  }
  {
    id = "us-txc";
    cc = "us";
    country = "USA";
    city = "McAllen, TX";
    flag = "🇺🇸";
    relayPrefix = "us-txc-wg-";
    iface = "wg-lan-us-txc";
    dir = "/var/lib/mullvad-lan-us-txc";
    confUnit = "mullvad-lan-us-txc-conf";
    table = 907;
    mark = "0x59000000";
    static = false;
    default = false;
  }
  {
    id = "us-uyk";
    cc = "us";
    country = "USA";
    city = "Secaucus, NJ";
    flag = "🇺🇸";
    relayPrefix = "us-uyk-wg-";
    iface = "wg-lan-us-uyk";
    dir = "/var/lib/mullvad-lan-us-uyk";
    confUnit = "mullvad-lan-us-uyk-conf";
    table = 908;
    mark = "0x5a000000";
    static = false;
    default = false;
  }
  {
    id = "us-was";
    cc = "us";
    country = "USA";
    city = "Washington DC";
    flag = "🇺🇸";
    relayPrefix = "us-was-wg-";
    iface = "wg-lan-us-was";
    dir = "/var/lib/mullvad-lan-us-was";
    confUnit = "mullvad-lan-us-was-conf";
    table = 909;
    mark = "0x5b000000";
    static = false;
    default = false;
  }
  {
    id = "za-jnb";
    cc = "za";
    country = "South Africa";
    city = "Johannesburg";
    flag = "🇿🇦";
    relayPrefix = "za-jnb-wg-";
    iface = "wg-lan-za-jnb";
    dir = "/var/lib/mullvad-lan-za-jnb";
    confUnit = "mullvad-lan-za-jnb-conf";
    table = 910;
    mark = "0x5c000000";
    static = false;
    default = false;
  }
]
