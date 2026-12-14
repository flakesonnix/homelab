{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ./host.nix
    ./libvirt-remote.nix
    ./microvm-wait.nix
    ./microvm-packages.nix
    ./optional-data.nix
    ./soju.nix
    ./xmpp.nix
    ./cups-microvm.nix
    ./network-services-microvm.nix
    ./sshkeys-microvm.nix
    ./uptime-kuma-microvm.nix
    ./jellyfin-microvm.nix
    ./media-microvm.nix
    ./nixarr-microvm.nix
    ./ntp-microvm.nix
    ./lldap-microvm.nix
    ./radius-microvm.nix
    ./dns-microvm.nix
    ./artifacts-microvm.nix
    ./communication-microvm.nix
    ./remote-microvm.nix
    ./dash-microvm.nix
    ./i2p-microvm.nix
    ./musicbox-microvm.nix
    ./gpu.nix
    ./gaming-microvm.nix
    ./documents-microvm.nix
    ./wiki-microvm.nix
    # NetBox + LibreNMS (IPAM/monitoring; local DBs inside the VM).
    ./management-microvm.nix
    # DISABLED (stub VMs without real services, they only cost RAM/build time;
    # uncomment to activate — IPs/DNS stay reserved in vm-ips.nix, so there is
    # no address conflict):
    # ./identity-microvm.nix
    # ./postgres-microvm.nix
    # ./devops-microvm.nix
    # ./cloud-microvm.nix
    # ./sync-microvm.nix
    # ./maps-microvm.nix # Unimplemented maps stack; retain existing disk images.
    ./fxsync-microvm.nix
    ./openclaw-microvm.nix
  ];

  # All microvm tap interfaces join the LAN bridge.
  systemd.network.networks."24-lan-microvm" = {
    matchConfig.Name = "vm-*";
    networkConfig.Bridge = "br0";
  };
}
