{
  lib,
  osConfig,
  ...
}:
let
  # Declared by modules/nixos/plasma.nix. The profile is host-driven so the
  # same Home Manager configuration stays valid on hosts without Plasma.
  mac =
    osConfig.lucy.plasma.macos or {
      enable = false;
      theme = "dark";
      accent = "#0a84ff";
    };
in
{
  imports = [
    ./plasma/look.nix
    ./plasma/panels.nix
    ./plasma/kwin.nix
    ./plasma/apps.nix
  ];

  config = lib.mkIf mac.enable {
    # Declarative Plasma configuration (nix-community/plasma-manager).
    # Only these files are managed; everything else stays user-owned.
    programs.plasma = {
      enable = true;
      overrideConfig = true;
    };

    # Stylix's KDE target writes kdeglobals/kded5rc/kcminputrc as immutable
    # system defaults with the cyberdeck palette and Iosevka. The macOS
    # profile owns those files instead.
    stylix.targets.kde.enable = lib.mkForce false;
  };
}
