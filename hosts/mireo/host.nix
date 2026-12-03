{
  config,
  lib,
  pkgs,
  wrappers,
  frameworkLib,
  ...
}:
let
  projectLib = frameworkLib;
  inherit (import ../../lib/types.nix { inherit lib; }) checked packageRegistryType;
  packageRegistry = checked packageRegistryType (
    import ../../data/packages/system.nix { inherit pkgs; }
  );
  hostData = projectLib.framework.host.loadHostDirectory {
    inherit lib;
    root = ../../data/hosts/mireo;
    args = { inherit config pkgs wrappers; };
  };
in
{
  config = projectLib.framework.host.applyHost {
    inherit lib;
    host = hostData;
    presetRoot = ../../data/presets;
    roleRoot = ../../data/roles;
    inherit packageRegistry;
    packagePath = [ "lucy" ];
    basePackagePath = [
      "lucy"
      "basePackages"
    ];
    systemPackagePath = [
      "environment"
      "systemPackages"
    ];
    fontPackagePath = [
      "fonts"
      "packages"
    ];
  };
}
