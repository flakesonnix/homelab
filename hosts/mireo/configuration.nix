{ inputs, nixfleetPkgs, ... }:
{
  imports = [
    ../../nix-settings.nix
    ../../profiles/base.nix
    inputs.microvm.nixosModules.host
    ./default.nix
    ./grafana-microvm.nix
    ../../modules/nixos/cups.nix
    ../../modules/nixos/asterisk.nix
    ../../modules/nixos/voip.nix # services.voip SIP abstraction (eventphone 4309 live)
    ../../modules/nixos/uptime-kuma-sync.nix # services.uptime-kuma-sync declarative monitors
    ../../modules/nixos/nixfleet.nix
    ../../modules/nixos/sops.nix
    # Homelab platform modules.
    ../../modules/nixos/postgres.nix
    ../../modules/nixos/identity-openldap.nix
    ../../modules/nixos/identity-keycloak.nix
    ../../modules/nixos/dns-adguard.nix
    ../../modules/nixos/reverse-proxy.nix
    ../../modules/nixos/nextcloud.nix
    ../../modules/nixos/syncthing.nix
    ../../modules/nixos/immich.nix
    ../../modules/nixos/paperless.nix
    ../../modules/nixos/woodpecker.nix
    ../../modules/nixos/hydra.nix
    ../../modules/nixos/registry.nix
    ../../modules/nixos/attic.nix
    ../../modules/nixos/netbox.nix
    ../../modules/nixos/librenms.nix
    ../../modules/nixos/matrix.nix
    ../../modules/nixos/ntfy.nix
    ../../modules/nixos/rustdesk.nix
    ../../modules/nixos/osm.nix
    ../../modules/nixos/minecraft.nix # lucy.services.minecraft (~/mcserver wrapper)
    ../../modules/nixos/mopidy.nix # lucy.services.mopidy (music server, host ALSA)
    inputs.sops-nix.nixosModules.sops
    inputs.run0-sudo-shim.nixosModules.default
    ({ lib, ... }: {
      lucy.nixfleet.api.package = lib.mkDefault nixfleetPkgs.api;
      lucy.nixfleet.agent.package = lib.mkDefault nixfleetPkgs.agent;
    })
  ];
}
