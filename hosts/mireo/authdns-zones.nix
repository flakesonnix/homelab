# Public zones for the authdns primary, as declarative record data
# (rendered to zone files by modules/nixos/dns-authoritative.nix).
# Imported from live DNS 2026-12-31 (INWX x5, Cloudflare x2, Njalla x1).
# Before the NS cutover, diff every zone against the registrar export
# (INWX API nameserver.list / Cloudflare / Njalla) — enumeration may
# miss records. Bump a zone's `serial` on changes.
let
  # INWX zones: apex + wildcard to the gelbetasse VPS.
  vpsRecords = [
    "@ IN A 77.68.49.160"
    "@ IN AAAA 2a00:da00:f45e:d900::1"
    "* IN A 77.68.49.160"
    "* IN AAAA 2a00:da00:f45e:d900::1"
  ];
  vpsZone = domain: {
    inherit domain;
    records = vpsRecords;
  };
in
[
  (vpsZone "bici.casa")
  (vpsZone "cuddles.jetzt")
  (vpsZone "helianthus.jetzt")
  (vpsZone "nix2twink.gay")
  (vpsZone "radmobil.casa")

  {
    domain = "mrtuxa.tech";
    ttl = 300;
    refresh = 10000;
    retry = 2400;
    minimum = 1800;
    # No apex A/AAAA (parked, mail only via Cloudflare routing).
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
    records = [
      "@ IN A 77.68.49.160"
      "@ IN AAAA 2a00:da00:f45e:d900::1"
      "* IN A 77.68.49.160"
      "* IN AAAA 2a00:da00:f45e:d900::1"
      "@ IN MX 10 mail.gelbetasse.org."
      "@ IN TXT \"v=spf1 mx -all\""
      "_dmarc IN TXT \"v=DMARC1; p=reject; rua=mailto:postmaster@gelbetasse.org\""
      "mail IN TXT \"v=spf1 a -all\""
      # Glue for the in-zone nameservers. ns1 = VPS (stable). ns2 =
      # mireo/FritzBox: the A rotates with the ISP connection and the
      # AAAA prefix rotates on reconnect — update both here and in the
      # parent glue when they change; ns1 keeps answering meanwhile.
      "ns1 IN A 77.68.49.160"
      "ns1 IN AAAA 2a00:da00:f45e:d900::1"
      "ns2 IN A 2.213.63.110"
      "ns2 IN AAAA 2a02:3102:4ce0:6710:92de:80ff:feb7:7797"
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
