# Apply the shared data model; keep host-specific inputs in data/hosts/.
root:
{
  config,
  lib,
  pkgs,
  wrappers,
  frameworkLib,
  systemPackageRegistry,
  ...
}:
{
  config = frameworkLib.framework.host.applyHost {
    inherit lib;
    host = frameworkLib.framework.host.loadHostDirectory {
      inherit lib root;
      args = { inherit config pkgs wrappers; };
    };
    presetRoot = ../data/presets;
    roleRoot = ../data/roles;
    packageRegistry = systemPackageRegistry;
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
