{ inputs, self, ... }:
{
  flake.nixfleetArtifacts = import ../nixfleet/manifest.nix {
    inherit (inputs.nixpkgs) lib;
    pkgs = import inputs.nixpkgs { system = "x86_64-linux"; };
    configurations = self.nixosConfigurations;
    deployNodes = self.deploy.nodes or { };
  };
}
