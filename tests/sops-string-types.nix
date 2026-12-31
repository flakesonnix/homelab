# sops-nix installs every declared secret as a plain string file;
# a value stored as YAML int/float/bool (e.g. a numeric-only password
# saved unquoted in the sops editor -> ENC[...,type:int]) makes
# sops-install-secrets fail at activation ("the value of key ... is
# not a string") and rolls back the whole switch. The ENC blob's
# type tag is readable without decryption, so fail here at build
# time instead. Pattern after Mic92/sops-nix#848.
{ pkgs, self }:
pkgs.runCommand "sops-string-types-check" { } ''
  set -euo pipefail
  echo "=== sops string types (every ENC value must be type:str) ==="
  fail=0
  for f in ${self}/hosts/*/secrets.yaml; do
    [ -f "$f" ] || continue
    bad=$(grep -o 'type:[a-z]*' "$f" | grep -vE '^type:(str|comment)$' | sort | uniq -c || true)
    if [ -n "$bad" ]; then
      echo "FAIL: $f contains non-string sops values:" >&2
      echo "$bad" >&2
      grep -E 'type:(int|float|bool)' "$f" | cut -d: -f1 | tr -d ' ' | sort -u | sed 's/^/  key: /' >&2 || true
      fail=1
    fi
  done
  if [ "$fail" != 0 ]; then
    echo "Fix: requote the value as string in the sops editor (\"...\"), re-encrypt, commit." >&2
    exit 1
  fi
  echo "  OK: all sops values are strings"
  touch "$out"
''
