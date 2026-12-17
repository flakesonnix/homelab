# Opt-in profile: adds Aqua to the existing login manager, never selects it as
# default. Removing this import removes Aqua without modifying dwl settings.
{ ... }:
{
  imports = [ ../modules/nixos/aqua.nix ];
  lucy.aqua.enable = true;
  # The live picture dwl also uses; read at runtime, picked up when the
  # background service restarts after the file changes.
  lucy.aqua.settings.wallpaper = "/home/lucy/Pictures/wallpaper.webp";
}
