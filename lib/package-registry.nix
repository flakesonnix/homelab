{ lib, pkgs }:
type:
let
  inherit (import ./types.nix { inherit lib; }) checked packageRegistryType;
in
checked packageRegistryType (import (../data/packages + "/${type}.nix") { inherit pkgs; })
