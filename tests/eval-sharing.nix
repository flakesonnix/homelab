{
  pkgs,
  lib,
  self,
  nixweave,
}:
let
  # nixweave framework, enriched like flake/hosts.nix (modules access
  # frameworkLib.packageRegistry for registry fallbacks).
  frameworkLib = nixweave.lib.framework // {
    packageRegistry =
      { pkgs, root }:
      import (nixweave.outPath + "/lib/package-registry.nix") {
        inherit pkgs root lib;
      };
  };
  registry = {
    fixture = {
      description = "Shared registry fixture";
      packages = {
        system = [ pkgs.hello ];
        home = [ pkgs.hello ];
      };
    };
  };
  systemArgs = {
    inherit lib pkgs frameworkLib;
    config.lucy = {
      fixture = true;
      basePackages = [ ];
      hostPackages = [ ];
    };
  };
  systemModule = import ../modules/nixos/packages.nix (
    systemArgs // { systemPackageRegistry = registry; }
  );
  fallbackModule = import ../modules/nixos/packages.nix systemArgs;
  # Registry collection now lives in modules/nixos/home-env.nix
  # (merged.lucy.programs -> collectTargetPackages); exercise the same
  # framework call here with the fixture registry.
  homeModule = {
    options.lucy.programs.fixture = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    config.home.packages = frameworkLib.framework.package.collectTargetPackages {
      enabledAttrs = {
        fixture = true;
      };
      inherit registry;
      target = "home";
    };
  };
  hostArgs = {
    inherit lib pkgs;
    config.fixture = true;
    wrappers.fixture = true;
    inputs.fixture = true;
    systemPackageRegistry = registry;
    frameworkLib.framework.host = {
      loadHostDirectory = args: args;
      applyHost = args: args;
    };
  };
  hosts = [
    (import ../hosts/p53/host.nix hostArgs).config
    (import ../hosts/mireo/host.nix hostArgs).config
  ];
  mkRegistry = import (nixweave.outPath + "/lib/package-registry.nix") {
    inherit lib pkgs;
    root = ../data/packages;
  };
  systemRegistry = mkRegistry "system";
  homeRegistry = mkRegistry "home";
  libraryRegistry =
    (import (nixweave.outPath + "/lib/default.nix") pkgs).mkPackageRegistry ../data/packages
      "home";
  ci = (import (nixweave.outPath + "/lib/default.nix") pkgs).ciScripts;
  eagerCheck = ci.mkCheckApp {
    name = "eager-check";
    evalValues = {
      formatter = pkgs.hello.drvPath;
      rebuild = "app";
    };
  };
  brokenApp = ci.mkCheckApp {
    name = "broken-check";
    evalValues.broken = throw "Evaluation checks must not be skipped";
  };
  brokenCheck = builtins.tryEval brokenApp.drvPath;
  data = import (nixweave.outPath + "/lib/framework/framework/data.nix");
  roleArgs = {
    root = ../data/roles;
    names = [
      "core"
      "desktop"
    ];
  };
  roles = data.loadRoles roleArgs;
in
# Injected registries must feed both option declarations and package selection.
assert systemModule.options.lucy ? fixture;
assert !(systemModule.options.lucy ? firefox);
assert
  systemModule.config.environment.systemPackages == [
    pkgs.nodejs_22
    pkgs.gnome-tweaks
    pkgs.hello
  ];
assert systemModule.config.users.users.lucy.packages == [ ];
assert fallbackModule.options.lucy ? clion;
assert homeModule.options.lucy.programs ? fixture;
assert homeModule.config.home.packages == [ pkgs.hello ];
# Both thin host entry points must forward all data-model inputs unchanged.
assert
  map (host: host.host.root) hosts == [
    ../data/hosts/p53
    ../data/hosts/mireo
  ];
assert lib.all (
  host:
  host.packageRegistry == registry
  && host.host.args.config.fixture
  && host.host.args.wrappers.fixture
  && host.host.args.pkgs.hello.drvPath == pkgs.hello.drvPath
  && host.packagePath == [ "lucy" ]
  &&
    host.basePackagePath == [
      "lucy"
      "basePackages"
    ]
  &&
    host.systemPackagePath == [
      "environment"
      "systemPackages"
    ]
  &&
    host.fontPackagePath == [
      "fonts"
      "packages"
    ]
  && host.roleRoot == ../data/roles
  && host.presetRoot == ../data/presets
) hosts;
# Sharing must retain typed defaults and the existing library entry point.
assert systemRegistry.clion.packages.home == [ ];
assert homeRegistry.comma.packages.system == [ ];
assert libraryRegistry.comma.description == homeRegistry.comma.description;
# Host/home role loading must keep identical targeting and import semantics.
assert frameworkLib.framework.host.loadRoles roleArgs == roles;
assert frameworkLib.framework.home.loadRoles roleArgs == roles;
assert data.loadRoles (roleArgs // { target = "home"; }) == map (role: role.home) roles;
assert data.loadRoles (roleArgs // { target = "missing"; }) == roles;
assert
  data.importData {
    path = ../data/roles/core.nix;
    args = { };
  } == import ../data/roles/core.nix;
assert
  data.importData {
    path = ./missing-eval-data.nix;
    args = { };
    fallback = [ "missing" ];
  } == [ "missing" ];
assert
  (data.importData {
    path = ../data/packages/home.nix;
    args = { inherit pkgs; };
  }).comma.description == homeRegistry.comma.description;
# Values must be checked before the script can be built or substituted.
assert !brokenCheck.success;
pkgs.runCommand "eval-sharing-check" { } ''
  ${eagerCheck}/bin/eager-check
  if ${pkgs.gnugrep}/bin/grep -q 'nix eval' ${eagerCheck}/bin/eager-check; then
    echo "Eager checks must not start another evaluator" >&2
    exit 1
  fi
  ${self.apps.${pkgs.stdenv.hostPlatform.system}.check-light.program}
  ! ${pkgs.gnugrep}/bin/grep -q '^nix eval ' \
    ${self.apps.${pkgs.stdenv.hostPlatform.system}.check-light.program}
  test "$(${pkgs.gnugrep}/bin/grep -c '^nix build ' \
    ${self.apps.${pkgs.stdenv.hostPlatform.system}.check.program})" -eq 1
  touch "$out"
''
