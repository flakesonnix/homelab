{
  lib,
  stylix,
  nix-flatpak,
  frameworkLib,
  plasma-manager,
  wrappers,
  ...
}:
{
  home-manager.backupFileExtension = "hm-backup";

  home-manager.users.lucy = {
    imports = [
      ../../home/lucy
      stylix.homeModules.stylix
      nix-flatpak.homeManagerModules.nix-flatpak
      # Declares programs.plasma for modules/home/plasma.nix; inert unless
      # that module enables it.
      plasma-manager.homeModules.plasma-manager
    ];
    nixpkgs.config.allowUnfree = true;
  };

  home-manager.extraSpecialArgs = {
    inherit frameworkLib wrappers;
  };
}
