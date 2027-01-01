{ inputs, ... }:
{
  imports = [
    ../../nix-settings.nix
    ../../profiles/desktop.nix
    ./default.nix
    ../../modules/nixos/audio-stream.nix
    inputs.nixhearth.nixosModules.epg-refresh # services.epg-refresh: daily Jellyfin XMLTV guide (nixhearth)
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
        # /boot ist 8.8 GB (ehem. 1 GB, ENOSPC bei Gen 240, Okt 2026):
        # 3 Generationen reichen dicke, Rest ist OpenCore-Installer.
        configurationLimit = 3;
      };
    })
    ../../modules/nixos/home-env.nix
    ../../modules/nixos/deskflow.nix
    ../../modules/nixos/waydroid.nix
    inputs.run0-sudo-shim.nixosModules.default
  ];
}
