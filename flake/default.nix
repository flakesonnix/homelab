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
        dotfilesLib = import (inputs.nixweave.outPath + "/lib/default.nix") pkgs;
      };
    };

  flake = {
    lib = inputs.nixweave.lib.framework;

    nixosModules = {
      lucy-ca = import ../modules/nixos/lucy-ca.nix;
      dwl-scroll = inputs.meowscroll.nixosModules.dwl-scroll;
      nixhearth = inputs.nixhearth.nixosModules;
      nixos = import ../modules/nixos;
      # No "home" export: modules/home has no aggregator default.nix
      # (the real one is modules/nixos/home-env.nix, p53-only).
    };
  };
}
