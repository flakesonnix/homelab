{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ./host.nix
    ./libvirt-remote.nix
    ./microvm-wait.nix
    ./microvm-packages.nix
    ./optional-data.nix
    ./smol-upload.nix # SSD-staged uploads into the smolkitten pool (bypasses NFS sync)
    ./stalwart-backup.nix # nightly restic pull-backup of Stalwart on the gelbetasse VPS
    ./mail-microvm.nix # Stalwart VM for gelbetasse.org (migrated off the VPS; autostart after cutover)
    ./mail-backup.nix # nightly restic backup of the mail VM (+ encrypted copy on gelbetasse)
    ./soju.nix
    ./xmpp.nix
    ./cups-microvm.nix
    ./sshkeys-microvm.nix
    ./uptime-kuma-microvm.nix
    # Jellyfin runs directly on the host (data/hosts/mireo/services.nix);
    # the retired guest's volume images stay on disk for data migration.
    ./nixarr-microvm.nix
    ./ntp-microvm.nix
    ./lldap-microvm.nix # POSIX/SSSD directory for smolkitten only (no app auth)
    ./pocket-id-microvm.nix
    ./radius-microvm.nix
    ./dns-microvm.nix
    ./authdns-microvm.nix # Knot authoritative primary (public zones)
    ./wg-vps.nix # WireGuard to gelbetasse VPS (Caddy/Knot backbone)
    ./artifacts-microvm.nix
    ./communication-microvm.nix
    ./remote-microvm.nix
    ./dash-microvm.nix
    ./musicbox-microvm.nix
    ./gpu.nix
    ./documents-microvm.nix
    ./wiki-microvm.nix
    # Grafana/Prometheus guest (imported here, not only in
    # configuration.nix, so default.nix alone yields the full VM set).
    ./grafana-microvm.nix
    ./devops-microvm.nix
    ./fxsync-microvm.nix
    ./vaultwarden-microvm.nix
    ./openclaw-microvm.nix
  ];

  # All microvm tap interfaces join the LAN bridge.
  systemd.network.networks."24-lan-microvm" = {
    matchConfig.Name = "vm-*";
    networkConfig.Bridge = "br0";
  };
}
