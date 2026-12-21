#!/usr/bin/env bash
# iventoy-fetch-isos.sh — keep the common PXE ISOs in the iVentoy iso
# dir present and current.
#
# Managed images (latest stable per distro, SHA256-verified against
# upstream checksum files before the file goes live):
#   Ubuntu 24.04 LTS desktop, Debian netinst (current),
#   Fedora Workstation (latest stable), NixOS minimal (channel).
# Anything else in the dir (e.g. a Win11.iso symlink) is left alone;
# only older versions of the managed prefixes are removed.
#
# Usage: iventoy-fetch-isos.sh [--dry-run] [ISO_DIR]
#   ISO_DIR   default /var/lib/iventoy/iso
#   --dry-run only resolve versions/feed and report the plan
# Env: NIXOS_CHANNEL (default nixos-25.11),
#      RESERVE_BYTES (free space kept untouched, default 5 GiB)
#
# Runs under systemd (iventoy-fetch-isos.timer) and manually as root.

set -uo pipefail

ISO_DIR="/var/lib/iventoy/iso"
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -*) echo "unknown option: $arg" >&2; exit 2 ;;
    *) ISO_DIR="$arg" ;;
  esac
done

RESERVE_BYTES="${RESERVE_BYTES:-5368709120}" # 5 GiB
NIXOS_CHANNEL="${NIXOS_CHANNEL:-nixos-25.11}"
FAILED=()

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
die() { log "ERROR: $*"; exit 1; }

for cmd in curl sha256sum jq df awk grep sort tail; do
  command -v "$cmd" >/dev/null 2>&1 || die "required command missing: $cmd"
done

mkdir -p "$ISO_DIR" || die "cannot create ISO dir: $ISO_DIR"

# Single instance (timer + manual runs must not race downloads).
exec 9>"/tmp/iventoy-fetch-isos.lock"
if command -v flock >/dev/null 2>&1; then
  flock -n 9 || { log "another fetch is already running, exiting"; exit 0; }
fi

free_bytes() {
  df -PB1 "$ISO_DIR" | awk 'NR == 2 { print $4 }'
}

remote_size() {
  curl -fsSIL --max-time 60 "$1" | grep -i '^content-length:' | tail -n 1 |
    tr -d '\r' | awk '{ print $2 }'
}

sha256_of() { sha256sum "$1" | awk '{ print $1 }'; }

# download_verify <url> <expected-sha256> <dest> <size-or-empty>
download_verify() {
  local url="$1" want="$2" dest="$3" size="${4:-}"
  local part="${dest}.part"

  if [[ -f "$dest" && "$(sha256_of "$dest")" == "$want" ]]; then
    log "current: $(basename "$dest")"
    return 0
  fi
  if [[ "$DRY_RUN" == 1 ]]; then
    log "would fetch: $(basename "$dest") (${size:-unknown} bytes) <- $url sha256:${want:0:12}..."
    return 0
  fi

  local avail
  avail="$(free_bytes)"
  if [[ -n "$size" && "$avail" -lt $((size + RESERVE_BYTES)) ]]; then
    log "not enough free space for $(basename "$dest"): need $((size + RESERVE_BYTES)), have $avail"
    return 1
  fi

  log "downloading $(basename "$dest") <- $url"
  if ! curl -fL -sS --retry 3 --retry-delay 5 -C - -o "$part" "$url"; then
    log "resume failed for $(basename "$dest"), retrying from scratch"
    rm -f "$part"
    curl -fL -sS --retry 3 --retry-delay 5 -o "$part" "$url" || return 1
  fi
  if [[ "$(sha256_of "$part")" != "$want" ]]; then
    log "checksum mismatch for $(basename "$dest"), discarding download"
    rm -f "$part"
    return 1
  fi
  mv -f "$part" "$dest"
  log "installed: $(basename "$dest")"
}

# cleanup_old <glob...> — remove managed files other than the keeper.
cleanup_old() {
  local keep="$1"; shift
  local f
  shopt -s nullglob
  for f in "$@"; do
    [[ "$f" == "$keep" || "$f" == *.part ]] && continue
    log "removing superseded: $(basename "$f")"
    rm -f "$f"
  done
  shopt -u nullglob
}

ISO_URL="" ISO_SHA256="" ISO_FILE="" ISO_SIZE=""

fetch_ubuntu() {
  local sums line file hash
  sums="$(curl -fsSL --max-time 60 https://releases.ubuntu.com/24.04/SHA256SUMS)" || return 1
  line="$(grep -E 'ubuntu-24\.04[.0-9]*-desktop-amd64\.iso$' <<<"$sums" |
    awk '{ f=$2; sub(/^\*/, "", f); print f, $1 }' | sort -k1,1V | tail -n 1)"
  [[ -n "$line" ]] || return 1
  read -r file hash <<<"$line"
  ISO_FILE="$file"; ISO_SHA256="$hash"
  ISO_URL="https://releases.ubuntu.com/24.04/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_debian() {
  local sums line file hash
  sums="$(curl -fsSL --max-time 60 https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/SHA256SUMS)" || return 1
  line="$(awk '$2 ~ /^debian-[0-9][0-9.]*-amd64-netinst\.iso$/ { print $2, $1 }' <<<"$sums" |
    sort -k1,1V | tail -n 1)"
  [[ -n "$line" ]] || return 1
  read -r file hash <<<"$line"
  ISO_FILE="$file"; ISO_SHA256="$hash"
  ISO_URL="https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_fedora() {
  local json row
  json="$(curl -fsSL --max-time 60 https://getfedora.org/releases.json)" || return 1
  row="$(jq -r '[.[] | select(.variant=="Workstation" and .arch=="x86_64"
      and (.link | test("/iso/Fedora-Workstation-Live-[0-9]")))
      | select(.version | test("^[0-9]+$"))]
      | max_by(.version|tonumber) | [.link, .sha256, .size] | @tsv' <<<"$json")"
  [[ -n "$row" && "$row" != "null" ]] || return 1
  IFS=$'\t' read -r ISO_URL ISO_SHA256 ISO_SIZE <<<"$row"
  ISO_FILE="$(basename "$ISO_URL")"
}

fetch_nixos() {
  local line file hash
  line="$(curl -fsSL --max-time 60 "https://channels.nixos.org/$NIXOS_CHANNEL/latest-nixos-minimal-x86_64-linux.iso.sha256")" || return 1
  read -r hash file <<<"$line"
  [[ -n "$hash" && -n "$file" ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"
  ISO_URL="https://channels.nixos.org/$NIXOS_CHANNEL/latest-nixos-minimal-x86_64-linux.iso"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

run_one() {
  local name="$1" discover="$2" cleanup_glob="$3"
  ISO_URL="" ISO_SHA256="" ISO_FILE="" ISO_SIZE=""
  if ! "$discover"; then
    log "FAILED $name: cannot resolve latest release"
    FAILED+=("$name")
    return 0
  fi
  if download_verify "$ISO_URL" "$ISO_SHA256" "$ISO_DIR/$ISO_FILE" "$ISO_SIZE"; then
    if [[ "$DRY_RUN" != 1 ]]; then
      # shellcheck disable=SC2086 # glob expansion intentional
      cleanup_old "$ISO_DIR/$ISO_FILE" $cleanup_glob
    fi
  else
    log "FAILED $name: download/verify failed for $ISO_FILE"
    FAILED+=("$name")
  fi
}

log "iventoy ISO fetch into $ISO_DIR (dry-run=$DRY_RUN)"
run_one ubuntu fetch_ubuntu "$ISO_DIR"/ubuntu-24.04*-desktop-amd64.iso
run_one debian fetch_debian "$ISO_DIR"/debian-*-amd64-netinst.iso
run_one fedora fetch_fedora "$ISO_DIR"/Fedora-Workstation-Live-*.iso
run_one nixos fetch_nixos "$ISO_DIR"/nixos-minimal-*-x86_64-linux.iso

if [[ "$DRY_RUN" == 1 ]]; then
  log "dry-run done, failures: ${FAILED[*]:-none}"
  exit 0
fi

log "iso dir now:"
find "$ISO_DIR" -maxdepth 1 -name '*.iso' -exec ls -lhL {} +
if ((${#FAILED[@]})); then
  log "FAILED distros: ${FAILED[*]}"
  exit 1
fi
log "all ISOs current"
