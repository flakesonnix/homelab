{
  pkgs,
  lib,
  self,
}:
let
  inherit (self) inputs;
  host = inputs.nixpkgs.lib.nixosSystem {
    system = pkgs.stdenv.hostPlatform.system;
    specialArgs = { inherit inputs; };
    modules = [
      inputs.microvm.nixosModules.host
      ../hosts/mireo/microvm-packages.nix
      ({ pkgs, lib, ... }: {
        system.stateVersion = "25.11";
        nixpkgs.overlays = [
          (_: _: {
            # Equality of this attrset detects sharing without traversing pkgs.
            evalSharingProbe.call = value: value;
          })
        ];
        microvm.vms = {
          first.config.system.stateVersion = "25.11";
          second.config.system.stateVersion = "25.11";
          customOverlay.config = {
            system.stateVersion = "25.11";
            nixpkgs.overlays = [
              (_: _: { customOverlayPreserved = true; })
            ];
          };
          customPackages = {
            pkgs = pkgs.appendOverlays [
              (_: _: { customPackagesPreserved = true; })
            ];
            config.system.stateVersion = "25.11";
          };
          customArgument.config = {
            system.stateVersion = "25.11";
            _module.args.pkgs = lib.mkForce (
              pkgs.appendOverlays [
                (_: _: { customArgumentPreserved = true; })
              ]
            );
          };
          customGuestPackages.config = {
            system.stateVersion = "25.11";
            nixpkgs.pkgs = lib.mkForce (
              pkgs.appendOverlays [
                (_: _: { customGuestPackagesPreserved = true; })
              ]
            );
          };
          freshPackages = {
            pkgs = null;
            config.system.stateVersion = "25.11";
          };
          unoptimized.config = {
            system.stateVersion = "25.11";
            microvm.optimize.enable = false;
          };
        };
      })
    ];
  };
  unknownHost = host.extendModules {
    specialArgs.inputs = inputs // {
      microvm.outPath = toString ./unknown-microvm-input;
    };
  };
  guest = name: host.config.microvm.vms.${name}.config;
in
assert (guest "first").pkgs.evalSharingProbe == (guest "second").pkgs.evalSharingProbe;
assert (guest "first").pkgs.hello.drvPath == host.pkgs.hello.drvPath;
assert (guest "customOverlay").pkgs.customOverlayPreserved;
assert (guest "customPackages").pkgs.customPackagesPreserved;
assert (guest "customArgument").pkgs.customArgumentPreserved;
assert (guest "customGuestPackages").pkgs.customGuestPackagesPreserved;
assert !((guest "freshPackages").pkgs ? evalSharingProbe);
assert !(guest "unoptimized").config.microvm.optimize.enable;
assert (guest "unoptimized").pkgs.hello.drvPath == host.pkgs.hello.drvPath;
assert
  unknownHost.config.microvm.vms.first.config.pkgs.evalSharingProbe
  != unknownHost.config.microvm.vms.second.config.pkgs.evalSharingProbe;
pkgs.runCommand "microvm-eval-sharing-check" { } ''
  touch "$out"
''
