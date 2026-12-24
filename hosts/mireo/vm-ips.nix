# Single source of truth for static LAN IPs (microVMs on br0).
# Imported by the *-microvm.nix specs AND by the dnsmasq (dhcp-host) +
# AdGuard (hosts records) config generators — declare an IP once.
{
  grafana = "10.8.0.2";
  network-services = "10.8.0.3";
  cups = "10.8.0.6";
  sshkeys = "10.8.0.7";
  uptime-kuma = "10.8.0.9";
  # .10 freed 2026-12-24: Jellyfin VM retired (host service on 10.8.0.1:8096).
  ntp = "10.8.0.11";
  lldap = "10.8.0.12"; # POSIX/SSSD for smolkitten only; no app auth (SSO = Pocket ID)
  pocket-id = "10.8.0.13";
  # .29 (identity stub, never deployed) is reserved/free.
  postgres = "10.8.0.28";
  dns = "10.8.0.30";
  nextcloud = "10.8.0.14";
  netbox = "10.8.0.15";
  # LibreNMS shares the management microVM (two nginx vhosts on .15);
  # .16 stays reserved so no second VM is needed.
  librenms = "10.8.0.15";
  woodpecker = "10.8.0.17";
  hydra = "10.8.0.18";
  registry = "10.8.0.19";
  attic = "10.8.0.20";
  immich = "10.8.0.21";
  paperless = "10.8.0.22";
  matrix = "10.8.0.23";
  ntfy = "10.8.0.24";
  rustdesk = "10.8.0.25";
  syncthing = "10.8.0.26";
  osm = "10.8.0.27";
  dash = "10.8.0.32";
  fxsync = "10.8.0.31";
  nixarr = "10.8.0.33";
  musicbox = "10.8.0.35";
  wiki = "10.8.0.36";
  # FreeRADIUS (WPA-Enterprise for the Aruba AP).
  radius = "10.8.0.37";
  # .38 reused 2026-12-23 by openclaw (former gaming microVM slot);
  # .40 (former windows-gaming) stays freed.
  openclaw = "10.8.0.38";
  nanobot = "10.8.0.39";
}
