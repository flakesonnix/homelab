{ inputs, ... }:
let
  inherit (inputs)
    nixpkgs
    wrappers
    stylix
    nix-flatpak
    nixos-hardware
    nixGaming
    ewm
    plasma-manager
    ;
  frameworkLib = import ../lib/framework;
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
          systemPackageRegistry = import ../lib/package-registry.nix {
            inherit (nixpkgs) lib;
            inherit (host) pkgs;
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
      ewm
      plasma-manager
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
