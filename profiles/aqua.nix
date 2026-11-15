# Opt-in profile: adds Aqua to the existing login manager, never selects it as
# default. Removing this import removes Aqua without modifying dwl settings.
{ ... }:
{
  imports = [ ../modules/nixos/aqua.nix ];
  lucy.aqua.enable = true;
}
