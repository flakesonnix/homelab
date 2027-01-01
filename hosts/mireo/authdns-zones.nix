# Public zones for the authdns primary, as declarative record data
# (rendered to zone files by modules/nixos/dns-authoritative.nix).
# Imported from live DNS 2026-12-31 (INWX x5, Cloudflare x2, Njalla x1;
# db210.org re-verified against the Njalla API 2027-01-01).
# Before the NS cutover, diff every zone against the registrar export
# (INWX API nameserver.list / Cloudflare) — enumeration may miss
# records. Bump a zone's `serial` on changes.
#
# Address split: IPv4 -> gelbetasse VPS (stable, public edge), IPv6 ->
# mireo host GUA from the FritzBox PD for mireo-backed services (`home`
# helper); VPS-backed names (mail, TURN, apexes, wildcard) stay on the
# VPS for both families (`edge` helper). The mireo GUA prefix rotates
# on reconnect — update `mireoV6` (and the ns2 glue below) when it does.
let
  vpsV4 = "77.68.49.160";
  vpsV6 = "2a00:da00:f45e:d900::1";
  mireoV6 = "2a02:3102:4ce0:6710:92de:80ff:feb7:7797";

  # Name served by the VPS edge in both families.
  edge = name: [
    "${name} IN A ${vpsV4}"
    "${name} IN AAAA ${vpsV6}"
  ];
  # Name served from mireo: IPv4 via the VPS edge, IPv6 direct to mireo.
  home = name: [
    "${name} IN A ${vpsV4}"
    "${name} IN AAAA ${mireoV6}"
  ];

  # INWX zones: apex + wildcard to the gelbetasse VPS.
  vpsZone = subRecords: {
    records = edge "@" ++ edge "*" ++ subRecords;
  };
in
[
  (
    vpsZone [ ]
    // {
      domain = "bici.casa";
      serial = 2026123102;
      records = edge "@" ++ edge "*" ++ edge "www";
    }
  )
  (
    vpsZone [ ]
    // {
      domain = "radmobil.casa";
      serial = 2026123102;
      records = edge "@" ++ edge "*" ++ edge "www";
    }
  )
  (
    vpsZone [ ]
    // {
      domain = "cuddles.jetzt";
      serial = 2026123101;
    }
  )
  (
    vpsZone [ ]
    // {
      domain = "nix2twink.gay";
      serial = 2026123102;
      records = edge "@" ++ edge "*" ++ home "chat" ++ home "rtc" ++ edge "turn"; # coturn lives on the VPS (layer4)
    }
  )
  (
    vpsZone [ ]
    // {
      domain = "helianthus.jetzt";
      serial = 2026123102;
      records = edge "@" ++ edge "*" ++ home "status" ++ home "id";
    }
  )

  {
    domain = "mrtuxa.tech";
    ttl = 300;
    refresh = 10000;
    retry = 2400;
    minimum = 1800;
    # Mail-only domain (kept for @mrtuxa.tech mail): no apex A/AAAA, no
    # web services. Mail via Cloudflare Email Routing for now; a later
    # move to Stalwart adds mail/MX/SPF/DKIM/DMARC records here.
    records = [
      "@ IN MX 24 route3.mx.cloudflare.net."
      "@ IN MX 46 route2.mx.cloudflare.net."
      "@ IN MX 76 route1.mx.cloudflare.net."
      "@ IN TXT \"v=spf1 include:_spf.mx.cloudflare.net ~all\""
    ];
  }

  {
    domain = "gelbetasse.org";
    ttl = 300;
    minimum = 300;
    serial = 2026123102;
    records =
      edge "@"
      ++ edge "*"
      ++ edge "mail"
      ++ edge "mx1"
      ++ edge "autoconfig"
      ++ edge "search"
      ++ edge "watch"
      ++ edge "matrix"
      ++ home "vault"
      ++ home "ci"
      ++ home "ap515"
      ++ [
        "@ IN MX 10 mail.gelbetasse.org."
        "@ IN TXT \"v=spf1 mx -all\""
        "_dmarc IN TXT \"v=DMARC1; p=reject; rua=mailto:postmaster@gelbetasse.org\""
        "mail IN TXT \"v=spf1 a -all\""
        # Glue for the in-zone nameservers. ns1 = VPS, stable in both
        # families (keeps answering if mireo/home is down). ns2 =
        # mireo/FritzBox: the A rotates with the ISP connection and the
        # AAAA prefix rotates on reconnect — update both here and in
        # the parent glue when they change.
        "ns1 IN A ${vpsV4}"
        "ns1 IN AAAA ${vpsV6}"
        "ns2 IN A 2.213.63.110"
        "ns2 IN AAAA ${mireoV6}"
      ];
  }

  {
    domain = "db210.org";
    ttl = 10800; # matches the Njalla zone records (verified via API 2027-01-01)
    refresh = 21600;
    retry = 7200;
    # mail.db210.org is an explicit A off-wildcard. NOTE: the parent
    # still publishes a DS record — remove it at the NS cutover unless
    # the zone gets signed.
    records = [
      "@ IN A 188.220.148.24"
      "@ IN AAAA 2a13:d200:11:1::1"
      "* IN A 188.220.148.24"
      "* IN AAAA 2a13:d200:11:1::1"
      "@ IN MX 10 mail.db210.org."
      "mail IN A 95.215.19.18"
    ];
  }
]
