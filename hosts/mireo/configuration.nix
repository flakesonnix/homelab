{ inputs, ... }:
{
  imports = [
    ../../nix-settings.nix
    ../../profiles/base.nix
    inputs.microvm.nixosModules.host
    ./default.nix
    ./mullvad-wg.nix # separate sops-backed tunnels for nixarr and the LAN
    ./lan-vpn.nix
    ../../modules/nixos/cups.nix
    ../../modules/nixos/asterisk.nix
    ../../modules/nixos/voip.nix # services.voip SIP abstraction (eventphone 4309 live)
    ../../modules/nixos/uptime-kuma-sync.nix # services.uptime-kuma-sync declarative monitors
    ../../modules/nixos/netwatch.nix # services.netwatch LAN inventory WebUI (loopback, Caddy+ldap-guard front)
    ../../modules/nixos/sops.nix
    # Shared service modules come from profiles/base.nix.
    # Retain this import position: its polkit rule must follow the base policy.
    ../../modules/nixos/minecraft.nix
    inputs.sops-nix.nixosModules.sops
    inputs.run0-sudo-shim.nixosModules.default
  ];
}
