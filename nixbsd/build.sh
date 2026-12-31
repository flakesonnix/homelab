#!/usr/bin/env bash
# NixBSD P53 VM image build — verbose, colorful, self-explanatory.
# Usage: ./build.sh [--jobs N] [--push-cachix]
# Env:   SKIP_CHECK=1   skip the flake check pre-flight
#        JOBS=N         parallel builds (default: nproc/2)
set -uo pipefail

# ---------------------------------------------------------------- setup
cd "$(dirname "$0")"

if [[ -t 1 ]]; then
  B=$'\033[1m'; DIM=$'\033[2m'; R=$'\033[0m'
  RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; BLU=$'\033[34m'
  MAG=$'\033[35m'; CYN=$'\033[36m'
else
  B=''; DIM=''; R=''; RED=''; GRN=''; YEL=''; BLU=''; MAG=''; CYN=''
fi

JOBS="${JOBS:-$(( $(nproc) / 2 ))}"
PUSH_CACHIX=0
for arg in "$@"; do
  case "$arg" in
    --jobs=*) JOBS="${arg#--jobs=}" ;;
    --push-cachix) PUSH_CACHIX=1 ;;
    -h|--help)
      echo "Usage: $0 [--jobs=N] [--push-cachix]   (env: SKIP_CHECK=1, JOBS=N)"
      exit 0 ;;
    *) echo "${YEL}warn:${R} unknown arg $arg (ignored)" ;;
  esac
done

LOG="${LOG:-/tmp/nixbsd-image-build.log}"
RESULT_LINK="${RESULT_LINK:-./result-image}"

rule() { printf '%s╭%s╮%s\n' "$2" "$(printf '─%.0s' $(seq 1 74))" "$R"; }
sect() { printf '%s%s %s %s%s\n' "$2" "┤" "$1" "├" "$R"; }
ok()   { printf '  %s✓%s %s\n' "$GRN" "$R" "$1"; }
warn() { printf '  %s!%s %s\n' "$YEL" "$R" "$1"; }
die()  { printf '  %s✗%s %s\n' "$RED" "$R" "$1" >&2; exit 1; }

# ---------------------------------------------------------------- banner
clear 2>/dev/null || true
printf '%s\n' "$B$CYN"
cat <<'EOF'
    ███╗   ██╗██╗██╗  ██╗██████╗ ███████╗██████╗
    ████╗  ██║██║╚██╗██╔╝██╔══██╗██╔════╝██╔══██╗
    ██╔██╗ ██║██║ ╚███╔╝ ██████╔╝█████╗  ██║  ██║
    ██║╚██╗██║██║ ██╔██╗ ██╔══██╗██╔══╝  ██║  ██║
    ██║ ╚████║██║██╔╝ ██╗██████╔╝███████╗██████╔╝
    ╚═╝  ╚═══╝╚═╝╚═╝  ╚═╝╚═════╝ ╚══════╝╚═════╝
EOF
printf '%s' "$R"
printf '  %sFreeBSD/vm · dwl · greetd · ssh — building the P53 image%s\n' "$DIM" "$R"
printf '  %s%s\n\n' "$DIM" "──────────────────────────────────────────────────────────────────────────"

rule "" "$CYN"; sect "pre-flight" "$CYN"; rule "" "$CYN"

HOST_NAME="$(hostname)"
NIX_VERSION="$(nix --version 2>/dev/null || echo MISSING)"
CORES="$(nproc)"
FREE_DISK="$(df -h . | awk 'NR==2{print $4}')"
printf '  host        : %s%s%s\n' "$B" "$HOST_NAME" "$R"
printf '  nix         : %s\n' "$NIX_VERSION"
printf '  threads     : %s (jobs=%s, cores/job=2)\n' "$CORES" "$JOBS"
printf '  disk free   : %s %s\n' "$FREE_DISK" "$([ "${FREE_DISK%G}" -lt 25 ] 2>/dev/null && echo "$RED(low! closure wants tens of GiB)$R" || echo "")"
printf '  source dir  : %s\n' "$PWD"
printf '  log file    : %s\n' "$LOG"
printf '  out link    : %s\n\n' "$RESULT_LINK"

command -v nix >/dev/null || die "nix not found in PATH"
[[ -f flake.nix && -f configuration.nix ]] || die "not in the nixbsd dir (need flake.nix + configuration.nix)"

if [[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" == true ]]; then
  printf '  git         : %s (%s)\n\n' "$(git rev-parse --short HEAD)" "$(git branch --show-current)"
fi

# ---------------------------------------------------------------- check
if [[ "${SKIP_CHECK:-0}" != 1 ]]; then
  printf '  %s» evaluating flake (nix flake check)…%s\n' "$BLU" "$R"
  if nix flake check . >/tmp/nixbsd-flake-check.log 2>&1; then
    ok "flake check passed"
  else
    die "flake check failed — details in /tmp/nixbsd-flake-check.log (tail below)
$(tail -15 /tmp/nixbsd-flake-check.log | sed 's/^/    /')"
  fi
else
  warn "SKIP_CHECK=1 — skipping flake check"
fi

# ---------------------------------------------------------------- build
rule "" "$MAG"; sect "build .#image" "$MAG"; rule "" "$MAG"
printf '  %s» nix build .#image --max-jobs %s --cores 2%s\n' "$BLU" "$JOBS" "$R"
printf '  %s(full log: %s — dashboard updates every 2s, Ctrl-C stops the build)%s\n\n' "$DIM" "$LOG" "$R"
: > "$LOG"

START=$SECONDS
nix build .#image --out-link "$RESULT_LINK" --max-jobs "$JOBS" --cores 2 >>"$LOG" 2>&1 &
BUILD_PID=$!
trap 'kill "$BUILD_PID" 2>/dev/null; printf "\n  %s■ build interrupted by user%s\n" "$RED" "$R"; exit 130' INT

SPIN=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
i=0
while kill -0 "$BUILD_PID" 2>/dev/null; do
  i=$(( (i + 1) % ${#SPIN[@]} ))
  ELAPSED=$(( SECONDS - START ))
  BUILDING=$(grep -c '^building' "$LOG" 2>/dev/null || true)
  FETCHED=$(grep -c '^copying path' "$LOG" 2>/dev/null || true)
  LAST=$(grep '^building' "$LOG" 2>/dev/null | tail -1 | sed "s/^building '//;s/'\.\.\.//;s|.*/||")
  ERRORS=$(grep -c '^error' "$LOG" 2>/dev/null || true)
  printf '\r  %s %s⏱ %02d:%02d%s  building %s%s drv%s  fetched %s%s paths%s  errors %s%s%s  %s%s%s   ' \
    "${SPIN[$i]}" "$CYN" $((ELAPSED/60)) $((ELAPSED%60)) "$R" \
    "$B" "$BUILDING" "$R" "$B" "$FETCHED" "$R" \
    "$([ "$ERRORS" -gt 0 ] && echo "$RED$B" || echo "")" "$ERRORS" "$R" \
    "$DIM" "${LAST:0:44}" "$R"
  sleep 2
done
printf '\n'

set +e
wait "$BUILD_PID"; BUILD_RC=$?
set -e 2>/dev/null || true
trap - INT

ELAPSED=$(( SECONDS - START ))
printf '  elapsed     : %02d:%02d min\n' $((ELAPSED/60)) $((ELAPSED%60))
printf '  drv built   : %s\n' "$(grep -c '^building' "$LOG" || true)"
printf '  paths fetch : %s\n' "$(grep -c '^copying path' "$LOG" || true)"

if [[ $BUILD_RC -ne 0 ]]; then
  rule "" "$RED"; sect "BUILD FAILED (rc=$BUILD_RC)" "$RED"; rule "" "$RED"
  printf '  last errors from %s:\n\n' "$LOG"
  grep -E '^error|builder failed' "$LOG" | sort -u | head -10 | sed 's/^/    /'
  printf '\n  %show the damage:%s\n    tail -100 %s\n    drv=$(grep -o "/nix/store/[a-z0-9]*-.*\.drv" %s | head -1); nix log "$drv" | tail -30\n' \
    "$DIM" "$R" "$LOG" "$LOG"
  exit "$BUILD_RC"
fi

# ---------------------------------------------------------------- success
rule "" "$GRN"; sect "IMAGE READY" "$GRN"; rule "" "$GRN"
OUT="$(readlink -f "$RESULT_LINK")"
printf '  %s✓%s %s\n' "$GRN" "$R" "$OUT"
ls -lh "$OUT" 2>/dev/null | sed 's/^/    /'
if command -v qemu-img >/dev/null && [[ -f "$OUT/nixbsd-disk-image.qcow2" ]]; then
  qemu-img info "$OUT/nixbsd-disk-image.qcow2" | sed 's/^/    /'
fi
printf '  closure size: %s\n' "$(nix path-info -r --size "$OUT" 2>/dev/null | awk '{s+=$2} END {printf "%.1f GiB", s/1024/1024/1024}')"
printf '\n  %snext steps:%s\n' "$B" "$R"
printf '    VM + graphical console : %sNIX_DISK_IMAGE=/tmp/opencode/root.qcow2 nix run .%s\n' "$DIM" "$R"
printf '    SSH into the VM        : %sssh -p 2222 lucy@127.0.0.1%s  (after first-boot passwd lucy)\n' "$DIM" "$R"

# ---------------------------------------------------------------- cachix
if [[ $PUSH_CACHIX -eq 1 ]]; then
  rule "" "$CYN"; sect "cachix push meow" "$CYN"; rule "" "$CYN"
  if [[ -z "${CACHIX_AUTH_TOKEN:-}" ]]; then
    warn "CACHIX_AUTH_TOKEN not set — skipping push. Export it (Woodpecker secret cachix_auth_token) and run:"
    printf '    nix path-info -r %s | nix run nixpkgs#cachix -- push meow\n' "$OUT"
  else
    nix path-info -r "$OUT" | nix run nixpkgs#cachix -- push meow \
      && ok "closure pushed to cachix 'meow'" \
      || warn "cachix push failed (see above)"
  fi
fi

printf '\n  %s╔══════════════════════════════════════════════════════════════════╗%s\n' "$GRN" "$R"
printf '  %s║%s  %sDONE — nixbsd image built. Have fun in the VM. 🎉             %s║%s\n' "$GRN" "$R" "$B" "$GRN" "$R"
printf '  %s╚══════════════════════════════════════════════════════════════════╝%s\n\n' "$GRN" "$R"
