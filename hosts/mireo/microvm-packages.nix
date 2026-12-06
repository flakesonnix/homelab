# microvm.nix appends its optimization overlay separately in every guest.
# Share that identical package evaluation, but leave customized guests alone.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  optimizationPath = "${inputs.microvm}/nixos-modules/microvm/optimization.nix";
  # Fall back after upstream changes until its overlay is reviewed as static.
  knownOptimization =
    builtins.pathExists optimizationPath
    &&
      builtins.hashFile "sha256" optimizationPath
      == "babd773c21b587504bd564f850ab1358dc93fa81bc99376128aebdab4f2a38f6";
  # Read only the upstream module's static overlays. Its guest-dependent
  # settings are still evaluated normally in each VM.
  optimization = import optimizationPath {
    inherit lib;
    config = { };
    options = { };
  };
  sharedPkgs = pkgs.appendOverlays optimization.content.nixpkgs.overlays;
  sharePackages =
    { options, ... }:
    let
      overlayDefs = options.nixpkgs.overlays.definitionsWithLocations;
      packageDefs = options.nixpkgs.pkgs.definitionsWithLocations;
      stockOverlays =
        builtins.length overlayDefs == 1 && toString (builtins.head overlayDefs).file == optimizationPath;
      stockPackages =
        builtins.length packageDefs == 1
        && toString (builtins.head packageDefs).file == "${toString pkgs.path}/nixos/lib/eval-config.nix";
    in
    {
      # Use the normal evaluator whenever a guest supplies its own package set
      # or overlays. Never discard guest customization to obtain a cache hit.
      # Stay below explicit mkForce overrides of the pkgs module argument.
      _module.args.pkgs = lib.mkIf (knownOptimization && stockOverlays && stockPackages) (
        lib.mkOverride (lib.modules.defaultOverridePriority - 1) sharedPkgs
      );
    };
in
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { options, ... }:
        {
          config.extraModules = lib.mkIf (options.pkgs.highestPrio == (lib.mkOptionDefault null).priority) [
            sharePackages
          ];
        }
      )
    );
  };
}
