{ inputs, ... }:
{
  imports = [
    ./hosts.nix
    ./packages.nix
    ./checks.nix
    ./development.nix
    ./topology.nix
    ./deploy.nix
    ./nixfleet.nix
  ];

  systems = [ "x86_64-linux" ];

  perSystem =
    { pkgs, system, ... }:
    {
      apps = import ./apps.nix {
        inherit pkgs system;
        inherit (inputs) deploy-rs;
        nixfleetPkgs = import ../nixfleet { inherit pkgs; };
        dotfilesLib = import ../lib pkgs;
      };
    };

  flake = {
    lib = import ../lib/framework;

    nixosModules = {
      lucy-ca = import ../modules/nixos/lucy-ca.nix;
      dwl-scroll = import ../modules/nixos/dwl-scroll.nix;
      aqua = import ../modules/nixos/aqua.nix;
      nixos = import ../modules/nixos;
      home = import ../modules/home;
    };
  };
}
