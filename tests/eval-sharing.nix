{
  pkgs,
  lib,
  self,
}:
let
  frameworkLib = import ../lib/framework;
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
  homeModule = import ../home/lucy/programs/packages.nix registry {
    inherit lib pkgs frameworkLib;
    config.lucy.programs.fixture = true;
  };
  hostArgs = {
    inherit lib pkgs;
    config.fixture = true;
    wrappers.fixture = true;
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
  mkRegistry = import ../lib/package-registry.nix { inherit lib pkgs; };
  systemRegistry = mkRegistry "system";
  homeRegistry = mkRegistry "home";
  libraryRegistry = (import ../lib pkgs).mkPackageRegistry "home";
  ci = import ../lib/ci.nix pkgs;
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
assert fallbackModule.options.lucy ? firefox;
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
assert systemRegistry.firefox.packages.home == [ ];
assert homeRegistry.comma.packages.system == [ ];
assert libraryRegistry.comma.description == homeRegistry.comma.description;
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
