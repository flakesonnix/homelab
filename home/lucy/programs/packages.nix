packageRegistry:
{
  config,
  lib,
  frameworkLib,
  ...
}:
let
  projectLib = frameworkLib;
  packageFramework = projectLib.framework.package;
in
{
  options.lucy.programs = packageFramework.mkRegistryModule {
    inherit lib;
    registry = packageRegistry;
  };

  config = {
    home.packages = packageFramework.collectTargetPackages {
      enabledAttrs = config.lucy.programs;
      registry = packageRegistry;
      target = "home";
    };
  };
}
