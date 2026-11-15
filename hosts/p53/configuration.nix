{ inputs, nixfleetPkgs, ... }:
{
  imports = [
    ../../nix-settings.nix
    ../../profiles/desktop.nix
    ../../profiles/aqua.nix
    ./default.nix
    ../../modules/nixos/audio-stream.nix
    ../../modules/nixos/epg-refresh.nix # services.epg-refresh: täglicher Jellyfin-XMLTV-Guide
    ../../modules/nixos/fonts.nix
    ../../modules/nixos/gaming.nix
    ../../modules/nixos/gnome.nix
    ../../modules/nixos/gnome-extensions.nix
    ../../modules/nixos/plasma.nix
    ../../modules/nixos/sunshine.nix
    ../../modules/nixos/nvidia.nix
    ../../modules/nixos/nvidia-resume.nix
    ../../modules/nixos/niri.nix
    ../../modules/nixos/ewm.nix
    inputs.ewm.nixosModules.default
    ../../modules/nixos/serial-getty.nix
    ../../modules/nixos/sops.nix
    ../../modules/nixos/waybar.nix
    inputs.sops-nix.nixosModules.sops
    inputs.home-manager.nixosModules.home-manager
    inputs.lanzaboote.nixosModules.lanzaboote
    ({ lib, ... }: {
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
        # /boot ist nur 1 GB, ein initrd allein ~218 MB: höchstens 3
        # Generationen behalten, sonst läuft die ESP wieder voll (ENOSPC
        # bei Gen 240, Okt 2026).
        configurationLimit = 3;
      };
    })
    ../../modules/nixos/hm-base.nix
    ../../modules/nixos/deskflow.nix
    ../../modules/nixos/waydroid.nix
    ../../modules/nixos/nixfleet.nix
    inputs.run0-sudo-shim.nixosModules.default
    ({ lib, ... }: {
      lucy.nixfleet.api.package = lib.mkDefault nixfleetPkgs.api;
      lucy.nixfleet.agent.package = lib.mkDefault nixfleetPkgs.agent;
    })
  ];
}
