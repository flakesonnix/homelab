{ inputs, ... }:
let
  inherit (inputs)
    nixpkgs
    wrappers
    stylix
    nix-flatpak
    nixos-hardware
    nixGaming
    ;
  # nixweave framework, enriched for this flake: modules access the
  # shared types/helpers/packageRegistry through frameworkLib instead
  # of importing lib/ files. Helpers/types are built from THIS
  # flake's nixpkgs pin (single pin; nixweave source via outPath).
  frameworkLib = inputs.nixweave.lib.framework // {
    types = import (inputs.nixweave.outPath + "/lib/types.nix") {
      inherit (nixpkgs) lib;
    };
    helpers = import (inputs.nixweave.outPath + "/lib/default.nix") nixpkgs.legacyPackages.x86_64-linux;
    packageRegistry =
      { pkgs, root }:
      import (inputs.nixweave.outPath + "/lib/package-registry.nix") {
        inherit pkgs root;
        inherit (nixpkgs) lib;
      };
  };
  mkHost =
    {
      modules,
      specialArgs ? { },
    }:
    let
      host = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        inherit modules;
        specialArgs = {
          inherit inputs;
          # Keep this outside _module.args: host validation needs the registry
          # before the module system can finish collecting config definitions.
          systemPackageRegistry = frameworkLib.packageRegistry {
            inherit (host) pkgs;
            root = ../data/packages;
          } "system";
        }
        // specialArgs;
      };
    in
    host;
  p53SpecialArgs = {
    inherit
      wrappers
      stylix
      nix-flatpak
      nixos-hardware
      nixGaming
      frameworkLib
      ;
  };
  mireoSpecialArgs = {
    inherit
      wrappers
      nixpkgs
      frameworkLib
      ;
  };
in
{
  flake.nixosConfigurations = {
    p53 = mkHost {
      specialArgs = p53SpecialArgs;
      modules = [ ../hosts/p53/configuration.nix ];
    };
    mireo = mkHost {
      specialArgs = mireoSpecialArgs;
      modules = [ ../hosts/mireo/configuration.nix ];
    };
    # scaffold:host-registrations
  };
}
