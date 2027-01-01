# Apply the shared data model; keep host-specific inputs in data/hosts/.
root:
{
  config,
  lib,
  pkgs,
  wrappers,
  frameworkLib,
  inputs,
  systemPackageRegistry,
  ...
}:
{
  config = frameworkLib.framework.host.applyHost {
    inherit lib;
    host = frameworkLib.framework.host.loadHostDirectory {
      inherit lib root;
      # Data files are plain functions of these args (not NixOS
      # modules), so thread flake inputs through for e.g. the
      # meowscroll keybinds preset in data/hosts/p53/settings.nix.
      args = {
        inherit
          config
          pkgs
          wrappers
          inputs
          ;
        # VM IPs (single source hosts/mireo/vm-ips.nix) for data files
        # that reference mireo guests (e.g. p53's woodpecker/ntp).
        vmIps = import ../hosts/mireo/vm-ips.nix;
      };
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
