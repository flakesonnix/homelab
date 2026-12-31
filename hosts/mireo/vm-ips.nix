# Single source of truth for static LAN IPs (microVMs on br0).
# Imported by the *-microvm.nix specs AND by the dnsmasq (dhcp-host) +
# AdGuard (hosts records) config generators — declare an IP once.
# IPs must be unique: dnsmasq dies on duplicate dhcp-host IPs (taking
# LAN DNS down), so generators assert uniqueness. Retired slots (.3
# network-services, .10 jellyfin-vm, .14 nextcloud, .15 management,
# .18 hydra-alias, .19 registry, .21 immich, .26 syncthing, .27 osm,
# .28 postgres-vm, .29 identity) were removed 2026-12-27 together with
# their stub guest specs; reuse only deliberately.
{
  grafana = "10.8.0.2";
  cups = "10.8.0.6";
  sshkeys = "10.8.0.7";
  uptime-kuma = "10.8.0.9";
  ntp = "10.8.0.11";
  lldap = "10.8.0.12"; # POSIX/SSSD for smolkitten only; no app auth (SSO = Pocket ID)
  pocket-id = "10.8.0.13";
  woodpecker = "10.8.0.17"; # devops guest (Woodpecker + Hydra)
  attic = "10.8.0.20";
  paperless = "10.8.0.22";
  matrix = "10.8.0.23";
  # Alias reservation only: ntfy runs inside the communication guest
  # (.23); generators map this name onto the matrix IP.
  ntfy = "10.8.0.24";
  rustdesk = "10.8.0.25";
  dns = "10.8.0.30";
  fxsync = "10.8.0.31";
  dash = "10.8.0.32";
  nixarr = "10.8.0.33";
  musicbox = "10.8.0.35";
  wiki = "10.8.0.36";
  # FreeRADIUS (WPA-Enterprise for the Aruba AP).
  radius = "10.8.0.37";
  # .38 reused 2026-12-23 by openclaw (former gaming microVM slot).
  openclaw = "10.8.0.38";
  nanobot = "10.8.0.39";
  vaultwarden = "10.8.0.40";
  authdns = "10.8.0.41"; # Knot authoritative primary for the public zones
  mail = "10.8.0.42"; # Stalwart (gelbetasse.org); public path via gelbetasse VPS front
}
