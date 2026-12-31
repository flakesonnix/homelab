#!/usr/bin/env bash
# NixBSD P53 VM image build — maximum verbosity edition.
# Usage: ./build.sh [--jobs=N] [--push-cachix] [--stream]
#   default    dashboard mode: live counters + rolling log window
#   --stream   raw live build output, timestamped & colorized
# Env: SKIP_CHECK=1  JOBS=N  LOG=path  RESULT_LINK=path  NO_DRYRUN=1
set -uo pipefail

cd "$(dirname "$0")"

if [[ -t 1 ]]; then
  B=$'\033[1m'; DIM=$'\033[2m'; R=$'\033[0m'
  RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; BLU=$'\033[34m'
  MAG=$'\033[35m'; CYN=$'\033[36m'
else
  B=''; DIM=''; R=''; RED=''; GRN=''; YEL=''; BLU=''; MAG=''; CYN=''
fi

JOBS="${JOBS:-$(( $(nproc) / 2 ))}"
PUSH_CACHIX=0; STREAM=0
for arg in "$@"; do
  case "$arg" in
    --jobs=*) JOBS="${arg#--jobs=}" ;;
    --push-cachix) PUSH_CACHIX=1 ;;
    --stream) STREAM=1 ;;
    -h|--help) echo "Usage: $0 [--jobs=N] [--push-cachix] [--stream]  (env: SKIP_CHECK=1 JOBS=N LOG=path NO_DRYRUN=1)"; exit 0 ;;
    *) printf '  %s!%s warn: unknown arg %s (ignored)\n' "$YEL" "$R" "$arg" ;;
  esac
done

LOG="${LOG:-/tmp/nixbsd-image-build.log}"
RESULT_LINK="${RESULT_LINK:-./result-image}"
START=$SECONDS
# Pull the FreeBSD closure from cachix 'meow' when available (the
# GitHub workflow pushes it there); public key only, no token needed.
MEOW_KEY="meow.cachix.org-1:rpU7Nkyd/gfCE/fkEZ10tno08XvdvlnVq2ut3RMoC/g="
NIX_COMMON=(--extra-substituters https://meow.cachix.org --extra-trusted-public-keys "$MEOW_KEY")
BUILD_CMD=(nix build "${NIX_COMMON[@]}" .#image --out-link "$RESULT_LINK" --max-jobs "$JOBS" --cores 2
           --print-build-logs --keep-going --show-trace --print-out-paths)

rule() { printf '%s╭%s╮%s\n' "$2" "$(printf '─%.0s' $(seq 1 74))" "$R"; }
sect() { printf '  %s┤ %s %s%s\n' "$2" "$B$1$R" "$2" "$R"; }
ok()   { printf '  %s✓%s %s\n' "$GRN" "$R" "$1"; }
warn() { printf '  %s!%s %s\n' "$YEL" "$R" "$1"; }
die()  { printf '  %s✗%s %s\n\n' "$RED" "$R" "$1" >&2; exit 1; }
kv()   { printf '  %-14s: %s\n' "$1" "$2"; }

colorize() {
  sed -E \
    -e "s/^building /$CYN&$R/" \
    -e "s/^copying path/$DIM&$R/" \
    -e "s/^error:.*/$RED$B&$R/" \
    -e "s/^warning:.*/$YEL&$R/" \
    -e "s/.*(failed|Failed|FAILED).*/$RED&$R/"
}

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
printf '  %sFreeBSD/vm · dwl · greetd · ssh — verbose image build%s\n' "$DIM" "$R"
printf '  %s%s\n\n' "$DIM" "──────────────────────────────────────────────────────────────────────────"

# ---------------------------------------------------------------- preflight
rule "" "$CYN"; sect "pre-flight" "$CYN"; rule "" "$CYN"; echo
command -v nix >/dev/null || die "nix not found in PATH — install nix first"
[[ -f flake.nix && -f configuration.nix ]] || die "not in the nixbsd dir (flake.nix + configuration.nix missing)"

FREE_DISK="$(df -h . | awk 'NR==2{print $4}')"
kv "host"        "$(hostname)  ($(uname -srm))"
kv "nix"         "$(nix --version)"
kv "threads"     "$(nproc)  →  jobs=$JOBS cores/job=2"
kv "memory"      "$(free -h 2>/dev/null | awk 'NR==2{print $2" total, "$7" available"}' || echo '?')"
kv "disk free"   "$FREE_DISK $([[ "${FREE_DISK%G}" -lt 25 ]] 2>/dev/null && echo "[$RED low — closure wants tens of GiB $R]" || echo '')"
kv "source"      "$PWD"
kv "log"         "$LOG"
kv "out-link"    "$RESULT_LINK"
kv "nix config"  "$(nix config show accept-flake-config 2>/dev/null | head -1)"
if [[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" == true ]]; then
  kv "git" "branch=$(git branch --show-current) commit=$(git rev-parse --short HEAD) dirty=$(git status --porcelain -- . | wc -l) files"
fi
printf '\n  %s» build command:%s\n' "$DIM" "$R"
printf '    %s%s%s\n\n' "$DIM" "${BUILD_CMD[*]}" "$R"
ok "pre-flight done"

# ---------------------------------------------------------------- flake check (verbose, live)
if [[ "${SKIP_CHECK:-0}" != 1 ]]; then
  rule "" "$BLU"; sect "flake check (live, --show-trace)" "$BLU"; rule "" "$BLU"; echo
  set -o pipefail
  nix flake check . --show-trace 2>&1 | tee /tmp/nixbsd-flake-check.log | colorize
  CHECK_RC=${PIPESTATUS[0]}
  set +o pipefail
  [[ $CHECK_RC -eq 0 ]] || die "flake check failed (rc=$CHECK_RC) — full log /tmp/nixbsd-flake-check.log"
  ok "flake check passed"
  echo
else
  warn "SKIP_CHECK=1 — flake check skipped"; echo
fi

# ---------------------------------------------------------------- dry-run preview
DRY_BUILD=0; DRY_FETCH=0
if [[ "${NO_DRYRUN:-0}" != 1 ]]; then
  rule "" "$BLU"; sect "closure preview (dry-run)" "$BLU"; rule "" "$BLU"; echo
  printf '  %s» nix build .#image --dry-run (counts only, nothing builds)…%s\n' "$DIM" "$R"
  DRY_OUT="$(nix build "${NIX_COMMON[@]}" .#image --dry-run --print-out-paths 2>&1 || true)"
  DRY_FETCH=$(printf '%s\n' "$DRY_OUT" | grep -Eo '^these [0-9]+ paths will be fetched' | grep -Eo '[0-9]+' | head -1 || echo 0)
  DRY_BUILD=$(printf '%s\n' "$DRY_OUT" | grep -Eo '^these [0-9]+ derivations will be built' | grep -Eo '[0-9]+' | head -1 || echo 0)
  if grep -q "will be built" <<<"$DRY_OUT"; then
    kv "to fetch"  "${DRY_FETCH:-?} paths (substituters)"
    kv "to build"  "${DRY_BUILD:-?} derivations (cross → x86_64-freebsd)"
    ok "closure preview done — that is the workload"
  else
    ok "everything already in store (nothing to build/fetch)"
  fi
  echo
fi

printf '  %sfull log goes to %s — happy building. Ctrl-C stops the build.%s\n\n' "$DIM" "$LOG" "$R"
: > "$LOG"

# ---------------------------------------------------------------- build
rule "" "$MAG"; sect "build .#image — GO" "$MAG"; rule "" "$MAG"; echo

if [[ $STREAM -eq 1 ]]; then
  # ----- stream mode: timestamped, colorized, everything live
  set -o pipefail
  "${BUILD_CMD[@]}" 2>&1 | tee "$LOG" | awk -v s="$(date +%s)" '
    { e = systime() - s; printf "[%02d:%02d:%02d] %s\n", e/3600, (e/60)%60, e%60, $0; fflush() }' \
    | sed -E -e "s/^(\[[0-9:]+\] building )/$CYN\1$R/" \
             -e "s/^(\[[0-9:]+\] copying )/$DIM\1$R/" \
             -e "s/^(\[[0-9:]+\] error:).*/$RED$B&$R/" \
             -e "s/^(\[[0-9:]+\] warning:).*/$YEL&$R/"
  BUILD_RC=${PIPESTATUS[0]}
  set +o pipefail
else
  # ----- dashboard mode: counters + rolling log window
  "${BUILD_CMD[@]}" >>"$LOG" 2>&1 &
  BUILD_PID=$!
  trap 'kill "$BUILD_PID" 2>/dev/null; printf "\033[?25h"; printf "\n  %s■ build interrupted by user (log: %s)%s\n" "$RED" "$LOG" "$R"; exit 130' INT
  [[ -t 1 ]] && printf '\033[?25l'   # hide cursor while dashboard runs
  printf '\033[s'                    # save cursor at dashboard top
  SPIN=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  i=0
  while kill -0 "$BUILD_PID" 2>/dev/null; do
    i=$(( (i + 1) % ${#SPIN[@]} ))
    ELAPSED=$(( SECONDS - START ))
    NBUILD=$(grep -c '^building' "$LOG" 2>/dev/null || true)
    NFETCH=$(grep -c '^copying path' "$LOG" 2>/dev/null || true)
    NERR=$(grep -c '^error' "$LOG" 2>/dev/null || true)
    ETA="?"
    if [[ "${DRY_BUILD:-0}" -gt 0 && $NBUILD -gt 0 && $ELAPSED -gt 0 ]]; then
      ETA=$(( ELAPSED * DRY_BUILD / NBUILD - ELAPSED ))
      [[ $ETA -lt 0 ]] && ETA=0
      ETA="$(printf '%02d:%02d' $((ETA/60)) $((ETA%60)))"
    fi
    DISK_NOW="$(df -h . | awk 'NR==2{print $4}')"
    LOAD_NOW="$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || echo '?')"
    # progress bar (from dry-run totals when known)
    PCT=0; BAR=""
    if [[ "${DRY_BUILD:-0}" -gt 0 ]]; then
      PCT=$(( NBUILD * 100 / DRY_BUILD )); [[ $PCT -gt 100 ]] && PCT=100
      FILLED=$(( PCT * 28 / 100 ))
      BAR="$(printf '█%.0s' $(seq 1 $FILLED 2>/dev/null))$(printf '░%.0s' $(seq 1 $((28-FILLED)) 2>/dev/null))"
    fi
    printf '\033[u\033[J'
    printf '  %s%s%s %s⏱ %02d:%02d%s  %s≈%s%s  load %s  disk %s free  errors %s%s%s\n' \
      "$CYN" "${SPIN[$i]}" "$R" "$B" $((ELAPSED/60)) $((ELAPSED%60)) "$R" "$B" "$ETA" "$R" \
      "$LOAD_NOW" "$DISK_NOW" \
      "$([[ "$NERR" -gt 0 ]] && echo "$RED$B" || echo '')" "$NERR" "$R"
    if [[ -n "$BAR" ]]; then
      printf '  %s[%s%s%s] %s%3d%%%s  built %s%s/%s%s  fetched %s%s%s\n' \
        "$GRN" "$BAR" "$R" "$GRN" "$B" "$PCT" "$R" "$B" "$NBUILD" "$DRY_BUILD" "$R" "$B" "$NFETCH" "$R"
    else
      printf '  building %s%s%s derivations · fetched %s%s%s paths\n' "$B" "$NBUILD" "$R" "$B" "$NFETCH" "$R"
    fi
    printf '  %sNOW BUILDING:%s\n' "$MAG" "$R"
    grep '^building' "$LOG" 2>/dev/null | tail -4 | sed "s/^building '/    ${SPIN[$i]} /;s/'\.\.\.//;s|/nix/store/[a-z0-9]*-||" | sed 's/^/  /'
    printf '  %s%s%s\n' "$DIM" "──────────────────────────────────────────────────────────────────────────" "$R"
    tail -10 "$LOG" 2>/dev/null | colorize | sed 's/^/  /'
    sleep 2
  done
  wait "$BUILD_PID"; BUILD_RC=$?
  trap - INT
  [[ -t 1 ]] && printf '\033[?25h'
  printf '\n'
fi

ELAPSED=$(( SECONDS - START ))
rule "" "$MAG"; sect "build finished rc=$BUILD_RC" "$MAG"; rule "" "$MAG"; echo
kv "elapsed"    "$(printf '%02d:%02d min' $((ELAPSED/60)) $((ELAPSED%60)))"
kv "drv built"  "$(grep -c '^building' "$LOG" || true)"
kv "paths fetch" "$(grep -c '^copying path' "$LOG" || true)"
kv "log"        "$LOG ($(du -h "$LOG" 2>/dev/null | cut -f1))"

if [[ $BUILD_RC -ne 0 ]]; then
  rule "" "$RED"; sect "BUILD FAILED" "$RED"; rule "" "$RED"; echo
  printf '  %sfailed derivations:%s\n' "$B" "$R"
  grep -E '^error: Cannot build' "$LOG" | sort -u | sed 's/^error: Cannot build /    /;s/.$//'
  printf '\n  %sfirst error lines:%s\n' "$B" "$R"
  grep -E '^error' "$LOG" | head -5 | sed 's/^/    /'
  printf '\n  dig deeper:%s\n    drv=$(grep -o "/nix/store/[a-z0-9]*-[^ ]*\\.drv" %s | head -1); nix log "$drv" | tail -40\n' "$DIM" "$LOG"
  exit "$BUILD_RC"
fi
ok "build succeeded"

# ---------------------------------------------------------------- success
rule "" "$GRN"; sect "IMAGE READY" "$GRN"; rule "" "$GRN"; echo
OUT="$(readlink -f "$RESULT_LINK")"
printf '  %s✓%s %s\n' "$GRN" "$R" "$OUT"
ls -lh "$OUT" 2>/dev/null | sed 's/^/    /'
if command -v qemu-img >/dev/null && [[ -f "$OUT/nixbsd-disk-image.qcow2" ]]; then
  qemu-img info "$OUT/nixbsd-disk-image.qcow2" | sed 's/^/    /'
fi
CLOSURE_SIZE="$(nix path-info -r --size "$OUT" 2>/dev/null | awk '{s+=$2} END {printf "%.1f GiB", s/1024/1024/1024}')"
kv "closure" "$CLOSURE_SIZE"
printf '\n  %snext steps:%s\n' "$B" "$R"
printf '    VM + graphical console : %sNIX_DISK_IMAGE=/tmp/opencode/root.qcow2 nix run .%s\n' "$DIM" "$R"
printf '    SSH into the VM        : %sssh -p 2222 lucy@127.0.0.1%s  (console: ttyv0 greetd, ttyv1+ getty)\n' "$DIM" "$R"

if [[ $PUSH_CACHIX -eq 1 ]]; then
  rule "" "$CYN"; sect "cachix push meow" "$CYN"; rule "" "$CYN"; echo
  if [[ -z "${CACHIX_AUTH_TOKEN:-}" ]]; then
    warn "CACHIX_AUTH_TOKEN not set — skipping push. Manually:"
    printf '    export CACHIX_AUTH_TOKEN=…   # Woodpecker secret cachix_auth_token\n'
    printf '    nix path-info -r %s | nix run nixpkgs#cachix -- push meow\n' "$OUT"
  else
    printf '  %s» pushing closure… (live)%s\n' "$BLU" "$R"
    if nix path-info -r "$OUT" | nix run nixpkgs#cachix -- push meow 2>&1 | tee /tmp/nixbsd-cachix.log; then
      ok "closure pushed to cachix 'meow'"
    else
      warn "cachix push failed — log /tmp/nixbsd-cachix.log"
    fi
  fi
fi

printf '\n  %s╔══════════════════════════════════════════════════════════════════╗%s\n' "$GRN" "$R"
printf '  %s║%s  %sDONE — nixbsd image built. Have fun in the VM. 🎉%s             %s║%s\n' "$GRN" "$R" "$B" "$R" "$GRN" "$R"
printf '  %s╚══════════════════════════════════════════════════════════════════╝%s\n\n' "$GRN" "$R"
