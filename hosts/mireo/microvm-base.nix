# Common NixOS module for all mireo microvms.
# Usage: imports = [ (import ./microvm-base.nix { name = "cups"; ip = "10.8.0.6"; interfaceId = "vm-cups"; }) ];
# name selects /var/lib/microvms/<name>/ on the host (stable SSH host keys;
# provision once per new VM: ssh-keygen -f .../ssh-host-keys/ssh_host_ed25519_key).
{
  ip,
  interfaceId,
  extraDns ? [ ],
  name,
}:
{ lib, ... }:
let
  keys = import ../../ssh-public-keys.nix { inherit lib; };
  hexDigit =
    d:
    builtins.elemAt [
      "0"
      "1"
      "2"
      "3"
      "4"
      "5"
      "6"
      "7"
      "8"
      "9"
      "a"
      "b"
      "c"
      "d"
      "e"
      "f"
    ] d;
  mac =
    let
      lastOctet = lib.toInt (lib.last (lib.splitString "." ip));
    in
    "02:00:00:10:08:${hexDigit (builtins.div lastOctet 16)}${hexDigit (lib.mod lastOctet 16)}";
in
{
  imports = [ ../../modules/nixos/lucy-ca.nix ];

  system.stateVersion = "25.11";

  # keys file holds one key per line (all owner keys); split into list
  # entries (tolerates trailing newline).
  users.users.root.openssh.authorizedKeys.keys = builtins.filter (k: k != "") (
    lib.splitString "\n" keys.lucy.servers
  );
  services.openssh = {
    enable = true;
    # Same policy as hosts (modules/nixos/base.nix): key-only root login.
    # Guests have no root password hash, so password auth could never
    # succeed — disabling it just shrinks the sshd surface on the LAN.
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  microvm.hypervisor = "qemu";
  # Virtio-balloon with free-page reporting + deflate-on-OOM (microvm.nix
  # defaults): idle guest pages are reported to the host and reclaimable
  # without an inflator timer, and the guest driver shrinks the balloon
  # under its own memory pressure. RAM audit 3 (2026-12-16) lever #2.
  microvm.balloon = true;
  microvm.interfaces = [
    {
      type = "tap";
      id = interfaceId;
      inherit mac;
    }
  ];
  microvm.shares = [
    {
      proto = "virtiofs";
      tag = "ro-store";
      source = "/nix/store";
      mountPoint = "/nix/.ro-store";
      # RAM (2026-12-14): --cache=auto let each per-VM virtiofsd hoard
      # file/inode caches duplicating the same host store (~7.4G RSS
      # across 21 daemons, worst 1.5G). metadata caches only metadata
      # in the daemon; file data still comes via the one shared host
      # page cache. Store is immutable, so no coherence risk.
      cache = "metadata";
    }
    # Stable host keys (host-provisioned, survive rebuilds/reboots —
    # without this every VM rebuild rotates keys and breaks automation
    # SSH like epg-refresh). Replaces the ephemeral default hostKeys.
    {
      proto = "virtiofs";
      tag = "ssh-host-keys";
      source = "/var/lib/microvms/${name}/ssh-host-keys";
      mountPoint = "/run/vm-host-keys";
      readOnly = true;
    }
  ];

  services.openssh.hostKeys = [
    {
      path = "/run/vm-host-keys/ssh_host_ed25519_key";
      type = "ed25519";
    }
  ];

  # systemd-resolved must stay enabled: networkd never writes
  # /etc/resolv.conf itself, it only hands its DNS servers (10.8.0.30/
  # 10.8.0.1 below) to resolved, which owns the stub-resolv.conf symlink.
  # Disabling resolved (RAM audit round 2, 2026-12-14) left openresolv
  # generating a nameserver-less resolv.conf; glibc then falls back to
  # 127.0.0.1 — which silently worked only in the dns guest (AdGuard
  # binds :53 there) while every other guest lost DNS (musicbox search/
  # playback broken 2026-12-14..16). Measured cost: ~3M per guest.
  services.resolved.enable = true;

  # Node metrics for the Grafana/Prometheus guest (10.8.0.2, vm-ips.nix):
  # every microVM exports host metrics on its LAN address; the firewall
  # rule below only accepts scrapes from the grafana guest itself (source
  # 10.8.0.2 / fd00:cafe:1::2), never LAN-wide. The exporter binds the
  # guest IPv4 only (ip argument), so it is not reachable on other
  # interfaces. Sleeping guests (autostart=false) simply report no data.
  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = ip;
  };
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -p tcp -s 10.8.0.2 --dport 9100 -j nixos-fw-accept
    ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::2 --dport 9100 -j nixos-fw-accept
  '';

  systemd.network.enable = true;
  systemd.network.networks."20-lan" = {
    matchConfig.Type = "ether";
    # IPv4 via DHCP reservation: dnsmasq pins this MAC to `ip`
    # (dhcp-host generated from the same vm-ips.nix, so the address
    # stays centrally declared). Gateway + DNS server arrive via DHCP
    # options (router 10.8.0.1, DNS 10.8.0.30 = AdGuard filter first,
    # host 10.8.0.1 fallback);
    # extraDns merges on top.
    # Static ULA mirrors the IPv4 last octet (10.8.0.N -> fd00:cafe:1::N),
    # same single source as the MAC above. On-link LAN needs no v6 route;
    # DNS serves the matching AAAA (dnsmasq host-record on the host).
    address = [ "fd00:cafe:1::${lib.last (lib.splitString "." ip)}/64" ];
    networkConfig = {
      DNS = [
        "10.8.0.30"
        "10.8.0.1"
      ]
      ++ extraDns;
      DHCP = "ipv4";
      IPv6AcceptRA = false;
    };
  };
}
