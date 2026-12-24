{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ./host.nix
    ./libvirt-remote.nix
    ./microvm-wait.nix
    ./microvm-packages.nix
    ./optional-data.nix
    ./merrick-g.nix
    ./smol-upload.nix # SSD-staged uploads into the smolkitten pool (bypasses NFS sync)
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
    ./artifacts-microvm.nix
    ./communication-microvm.nix
    ./remote-microvm.nix
    ./dash-microvm.nix
    ./musicbox-microvm.nix
    ./gpu.nix
    ./documents-microvm.nix
    ./wiki-microvm.nix
    # DISABLED (stub VMs without real services, they only cost RAM/build time;
    # uncomment to activate — IPs/DNS stay reserved in vm-ips.nix, so there is
    # no address conflict):
    # ./network-services-microvm.nix # self-described empty stub (2026-12-16)
    # ./media-microvm.nix # Immich dropped 2026-12-17; data volume retained on host
    # ./identity-microvm.nix
    # ./postgres-microvm.nix
    ./devops-microvm.nix
    # ./cloud-microvm.nix
    # ./sync-microvm.nix
    # ./maps-microvm.nix # Unimplemented maps stack; retain existing disk images.
    ./fxsync-microvm.nix
    ./nanobot-microvm.nix
    ./openclaw-microvm.nix
  ];

  # All microvm tap interfaces join the LAN bridge.
  systemd.network.networks."24-lan-microvm" = {
    matchConfig.Name = "vm-*";
    networkConfig.Bridge = "br0";
  };
}
