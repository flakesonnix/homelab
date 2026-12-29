# Shared helpers for tests/builders/<topic>.nix stub evals.
{ pkgs, lib }:
{
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;
  forceB = cond: msg: if cond then true else builtins.abort "BUILDER TEST ERROR: ${msg}";
  dotfilesLib = import ../../lib/default.nix pkgs;
  sopsStub =
    { lib, ... }:
    {
      options.sops = {
        secrets = lib.mkOption {
          type = lib.types.attrs;
          default = { };
        };
        placeholder = lib.mkOption {
          type = lib.types.attrs;
          default = { };
        };
        templates = lib.mkOption {
          type = lib.types.attrs;
          default = { };
        };
        defaultSopsFile = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
        };
      };
    };
}
