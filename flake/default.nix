{ inputs, self, ... }:
{
  imports = [
    ./hosts.nix
    ./packages.nix
    ./checks.nix
    ./development.nix
    ./topology.nix
    ./deploy.nix
  ];

  systems = [ "x86_64-linux" ];

  perSystem =
    { pkgs, system, ... }:
    {
      apps = import ./apps.nix {
        inherit pkgs system self;
        inherit (inputs) deploy-rs;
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
