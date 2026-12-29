#!/usr/bin/env python3
"""Batch-eval prototype: ONE `nix eval` for many stub configs.

Mirrors the disabled stubs in tests/default.nix (nixosEval at :393):
  iventoyDisabled  :554  -> assert :565-568
  torRelayDisabled :622  -> assert :635-641
  mopidyDisabled   :1117 -> assert :1122, :1147  (needs sopsStub :1203)
Nix only projects asserted attrs to JSON; Python asserts on the JSON.
Run: python3 tests/batch-prototype/run.py
"""
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]  # repo root

EXPR = """
let
  flake = builtins.getFlake "path:__ROOT__";
  pkgs = flake.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
  nixosEval = modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = builtins.currentSystem;
      inherit modules;
    }).config;
  sopsStub = { lib, ... }: {
    options.sops = {
      secrets = lib.mkOption { type = lib.types.attrs; default = { }; };
      placeholder = lib.mkOption { type = lib.types.attrs; default = { }; };
      templates = lib.mkOption { type = lib.types.attrs; default = { }; };
      defaultSopsFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path; default = null;
      };
    };
  };
  iventoyDisabled = nixosEval [ __ROOT__/modules/nixos/iventoy.nix ];
  torDisabled = nixosEval [ __ROOT__/modules/nixos/tor-relay.nix ];
  mopidyDisabled = nixosEval [ sopsStub __ROOT__/modules/nixos/mopidy.nix ];
in {
  iventoy = {
    enable = iventoyDisabled.lucy.services.iventoy.enable;
    hasService = iventoyDisabled.systemd.services ? iventoy;
  };
  tor = {
    enable = torDisabled.lucy.services.torRelay.enable;
    torEnable = torDisabled.services.tor.enable;
    hasForward = torDisabled.systemd.services ? tor-gelbetasse-forward;
  };
  mopidy = {
    enable = mopidyDisabled.lucy.services.mopidy.enable;
    hasService = mopidyDisabled.systemd.services ? mopidy;
  };
}
"""

EXPECTED = {
    "iventoy": {"enable": False, "hasService": False},
    "tor": {"enable": False, "torEnable": False, "hasForward": False},
    "mopidy": {"enable": False, "hasService": False},
}


def check(name, got, want):
    ok = got == want
    print(f"{'PASS' if ok else 'FAIL'}  {name}: got={got!r} want={want!r}")
    return ok


def main():
    expr = EXPR.replace("__ROOT__", str(ROOT))
    cmd = ["nix", "eval", "--impure", "--json", "--expr", expr]
    t0 = time.perf_counter()
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=900)
    dt = time.perf_counter() - t0
    print(f"nix eval (1 invocation, 3 stub configs): {dt:.2f}s, rc={proc.returncode}")
    if proc.returncode != 0:
        print("--- stderr (tail) ---\n" + "\n".join(proc.stderr.splitlines()[-30:]))
        return 1
    data = json.loads(proc.stdout)
    print("projected JSON:", json.dumps(data, sort_keys=True))
    oks = [check(k, data.get(k, {}).get(f), v)
           for k, fields in EXPECTED.items() for f, v in fields.items()]
    print(f"{sum(oks)}/{len(oks)} checks passed in {dt:.2f}s")
    return 0 if all(oks) else 1


if __name__ == "__main__":
    sys.exit(main())
