# Shared helpers for tests/builders/<topic>.nix stub evals.
{
  pkgs,
  lib,
  # Optional: only keygen.nix consumes dotfilesLib from here; other
  # builders pass just { pkgs, lib }. Threaded from tests/default.nix
  # (nixweave helpers) — there is no local lib/ copy anymore.
  dotfilesLib ? null,
}:
{
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;
  forceB = cond: msg: if cond then true else builtins.abort "BUILDER TEST ERROR: ${msg}";
  inherit dotfilesLib;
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
