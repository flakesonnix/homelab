{ inputs, ... }:
{
  imports = [
    ../../nix-settings.nix
    ../../profiles/desktop.nix
    ./default.nix
    ../../modules/nixos/audio-stream.nix
    ../../modules/nixos/epg-refresh.nix # services.epg-refresh: täglicher Jellyfin-XMLTV-Guide
    ../../modules/nixos/fonts.nix
    ../../modules/nixos/gaming.nix
    ../../modules/nixos/sunshine.nix
    ../../modules/nixos/nvidia.nix
    ../../modules/nixos/nvidia-resume.nix
    ../../modules/nixos/plasma.nix
    ../../modules/nixos/serial-getty.nix
    ../../modules/nixos/sops.nix
    ../../modules/nixos/waybar.nix
    inputs.sops-nix.nixosModules.sops
    inputs.stylix.nixosModules.stylix
    inputs.nix-flatpak.nixosModules.nix-flatpak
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
    ../../modules/nixos/home-env.nix
    ../../modules/nixos/deskflow.nix
    ../../modules/nixos/waydroid.nix
    inputs.run0-sudo-shim.nixosModules.default
  ];
}
