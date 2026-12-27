#!/usr/bin/env bash
# smol-upload — copy file(s) from this host into the smolkitten ZFS pool
# (merrick-g) without paying NFS-sync commit latency:
#   1. rsync to a staging dir on smolkitten's local NVMe (raw LAN speed)
#   2. move the staged files into the pool locally on smolkitten
#      (sequential local copy, ~100 MB/s measured)
# Writing into the pool over an NFS mount would be sync-bound
# (~10-20 MB/s): every WRITE RPC must commit to the HDD mirror
# (no SLOG) before the server replies. mireo mounts no pool; the
# staging path below needs no mount at all.
#
# Usage: smol-upload FILE... DEST
#   DEST = path inside the pool, as seen from smolkitten:
#     /merrick-g/...          canonical; rewritten to the bindfs view
#                             /mnt/zfs/merrick-g/... (lucy on smolkitten
#                             cannot write the direct mount, only the view)
#     /mnt/zfs/merrick-g/...  bindfs view, used as-is
#     relative/path           relative to the pool root
#   DEST ending in "/" — or naming an existing pool directory — is a
#   directory target. With a single FILE any other DEST is the exact
#   target file path (rename allowed). Multiple FILEs always target a
#   directory (created if needed). FILE basenames must be unique.
#
# Requirements: rsync + ssh locally; rsync + mv on smolkitten.
# Auth: this host's lucy ~/.ssh/id_ed25519 must be authorized for lucy
# on smolkitten (installed 2026-12-23). First run pins the host key
# via StrictHostKeyChecking=accept-new.
# Env: SMOLUP_TARGET  (default lucy@smolkitten.home.arpa)
#      SMOLUP_STAGING (default ~/.smol-upload-staging on smolkitten)
# Staging is removed on success; on failure it is kept for inspection.
set -euo pipefail

TARGET="${SMOLUP_TARGET:-lucy@smolkitten.home.arpa}"
# shellcheck disable=SC2088 # ~ must expand on the remote side
STAGING_ROOT="${SMOLUP_STAGING:-~/.smol-upload-staging}"
POOLVIEW="/mnt/zfs/merrick-g"
SSH_OPTS=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new)

die() { echo "smol-upload: $*" >&2; exit 1; }

[ $# -ge 2 ] || { echo "usage: smol-upload FILE... DEST" >&2; exit 2; }

files=("$@")
dest="${files[-1]}"
unset 'files[-1]'

# Directory sources given with a trailing slash must lose it, or rsync
# copies their *contents* into the staging root while the move step
# expects "$staging/<dir>/".
for i in "${!files[@]}"; do
  while [ "${files[i]}" != "/" ] && [ "${files[i]}" != "${files[i]%/}" ]; do
    files[i]="${files[i]%/}"
  done
done

total=0
declare -A seen_basenames=()
for f in "${files[@]}"; do
  [ -e "$f" ] || die "no such file: $f"
  base=$(basename -- "$f")
  [ -z "${seen_basenames[$base]+x}" ] || die "duplicate basename in sources: $base (staging would overwrite)"
  seen_basenames[$base]=1
  if [ -d "$f" ]; then
    size=$(du -sb -- "$f" | cut -f1)
  else
    size=$(stat -c%s -- "$f")
  fi
  total=$((total + size))
done

dir_intent=0
case "$dest" in
  */) dir_intent=1; dest="${dest%/}" ;;
esac
case "$dest" in
  "$POOLVIEW") dest_view="$POOLVIEW" ;;
  "$POOLVIEW"/*) dest_view="$dest" ;;
  /merrick-g) dest_view="$POOLVIEW" ;;
  /merrick-g/*) dest_view="$POOLVIEW/${dest#/merrick-g/}" ;;
  /*) die "DEST must be inside the pool (/merrick-g/...), got: $dest" ;;
  "") dest_view="$POOLVIEW" ;;
  *) dest_view="$POOLVIEW/$dest" ;;
esac
[ ${#files[@]} -gt 1 ] && dir_intent=1

# Staging run dir + free-space precheck on smolkitten.
remote_prep=$(ssh "${SSH_OPTS[@]}" "$TARGET" "mkdir -p $STAGING_ROOT && df --output=avail -B1 $STAGING_ROOT | tail -n 1 && mktemp -d $STAGING_ROOT/run.XXXXXX")
avail=$(printf '%s' "$remote_prep" | sed -n 1p | tr -d '[:space:]')
staging_run=$(printf '%s' "$remote_prep" | sed -n 2p)
[ -n "$staging_run" ] || die "could not create staging dir on $TARGET"
[ "$avail" -ge "$total" ] || die "not enough staging space on $TARGET: need $total B, have $avail B (staging root: $STAGING_ROOT)"

trap 'echo "smol-upload: failed; staging kept at $TARGET:$staging_run" >&2' ERR

# 1. Transfer to smolkitten's local NVMe staging (raw LAN speed).
rsync -a --partial --human-readable --info=progress2 -- "${files[@]}" "$TARGET:$staging_run/"

# Existing pool directory counts as directory target (single-file case).
if [ "$dir_intent" -eq 0 ] && [ ${#files[@]} -eq 1 ]; then
  if ssh "${SSH_OPTS[@]}" "$TARGET" "test -d $(printf %q "$dest_view")"; then
    dir_intent=1
  fi
fi

# 2. Move staged files into the pool locally on smolkitten.
if [ "$dir_intent" -eq 1 ]; then
  destdir="$dest_view"
  moves=()
  for f in "${files[@]}"; do
    moves+=("mv -- $(printf %q "$staging_run/$(basename -- "$f")") $(printf %q "$destdir/")")
  done
else
  destdir=$(dirname -- "$dest_view")
  moves=("mv -- $(printf %q "$staging_run/$(basename -- "${files[0]}")") $(printf %q "$dest_view")")
fi

remote_cmd="set -e; mkdir -p -- $(printf %q "$destdir")"
for m in "${moves[@]}"; do
  remote_cmd+="; $m"
done
remote_cmd+="; rm -rf -- $(printf %q "$staging_run")"
ssh "${SSH_OPTS[@]}" "$TARGET" "$remote_cmd"

trap - ERR
echo "smol-upload: done -> $TARGET:$dest_view"
