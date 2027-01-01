# Extra tracker/ad domains for the "Strikt" blocker profile (lan-vpn.nix
# renders these as dnsmasq address=/…/0.0.0.0 in front of AdGuard).
# Deliberately small and curated: the broad lists live in AdGuard Home
# (dns-microvm.nix); this is only the bonus layer on top for the strict
# profile. Domains match subdomains too (dnsmasq semantics).
[
  "google-analytics.com"
  "googletagmanager.com"
  "googlesyndication.com"
  "doubleclick.net"
  "stats.g.doubleclick.net"
  "adservice.google.com"
  "scorecardresearch.com"
  "quantserve.com"
  "criteo.com"
  "criteo.net"
  "adsrvr.org"
  "adnxs.com"
  "pubmatic.com"
  "rubiconproject.com"
  "casalemedia.com"
  "smartadserver.com"
  "taboola.com"
  "outbrain.com"
  "amazon-adsystem.com"
  "media.net"
  "exoclick.com"
  "popads.net"
  "propellerads.com"
  "zedo.com"
  "bidswitch.net"
  "inmobi.com"
  "chartbeat.com"
  "parsely.com"
  "hotjar.com"
  "fullstory.com"
]
