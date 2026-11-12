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
    yammat
    ;
  frameworkLib = import ../lib/framework;
  nixfleetPkgs = import ../nixfleet { pkgs = import nixpkgs { system = "x86_64-linux"; }; };
  mkHost =
    {
      modules,
      specialArgs ? { },
    }:
    nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      inherit modules;
      specialArgs = {
        inherit inputs nixfleetPkgs;
      }
      // specialArgs;
    };
  p53SpecialArgs = {
    inherit
      wrappers
      stylix
      nix-flatpak
      nixos-hardware
      nixGaming
      frameworkLib
      ewm
      ;
  };
  mireoSpecialArgs = {
    inherit
      wrappers
      yammat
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
