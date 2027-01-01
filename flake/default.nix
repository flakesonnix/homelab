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
    # Single source of truth for the repo version (see CHANGELOG.md).
    version = import ../version.nix;

    lib = (import ../lib/framework) // {
      version = import ../version.nix;
    };

    nixosModules = {
      lucy-ca = import ../modules/nixos/lucy-ca.nix;
      dwl-scroll = import ../modules/nixos/dwl-scroll.nix;
      nixos = import ../modules/nixos;
      # No "home" export: modules/home has no aggregator default.nix
      # (the real one is modules/nixos/home-env.nix, p53-only).
    };
  };
}
