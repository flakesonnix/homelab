{ inputs, self, ... }:
{
  # Keep nix-topology unpatched: importing an applyPatches derivation introduces
  # IFD and breaks `nix flake show`. Fix label overlap in the build output instead.
  imports = [ inputs.nix-topology.flakeModule ];

  perSystem =
    { pkgs, system, ... }:
    let
      dotfilesLib = import (inputs.nixweave.outPath + "/lib/default.nix") pkgs;
    in
    {
      topology.modules = [ ../topology.nix ];
      topology.nixosConfigurations = builtins.mapAttrs (
        _: cfg:
        cfg.extendModules {
          modules = [
            inputs.nix-topology.nixosModules.default
            ../modules/nixos/topology.nix
          ];
        }
      ) self.nixosConfigurations;

      packages.topology = pkgs.runCommand "topology-fixed" { } ''
        cp -r ${self.topology.${system}.config.output} $out
        chmod +w $out $out/network.svg
        ${dotfilesLib.topologyScripts.fixNetworkSvgApp { }}/bin/fix-network-svg $out/network.svg
      '';
    };
}
