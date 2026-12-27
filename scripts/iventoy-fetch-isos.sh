#!/usr/bin/env bash
# iventoy-fetch-isos.sh — keep the common PXE ISOs in the iVentoy iso
# dir present and current.
#
# Managed images (latest stable per distro, checksum-verified
# against upstream checksum files before the file goes live; only
# the newest version per prefix stays in the dir):
#   Ubuntu 24.04 LTS desktop, Debian netinst (current),
#   Fedora Workstation (latest stable), NixOS minimal (channel),
#   FreeBSD disc1, OpenBSD install, NetBSD full ISO (SHA512),
#   GhostBSD base ISO (official MATE image);
#   testing/rescue: MemTest86+ (unzipped from upstream .iso.zip),
#   SystemRescue, Clonezilla live, Hiren's BootCD PE, UBCD (pinned).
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

for cmd in curl sha256sum sha512sum jq unzip df awk grep sed sort tail; do
  command -v "$cmd" >/dev/null 2>&1 || die "required command missing: $cmd"
done

mkdir -p "$ISO_DIR" || die "cannot create ISO dir: $ISO_DIR"

# Single instance (timer + manual runs must not race downloads).
# Lockfile inside the (root-owned) ISO dir, never world-writable /tmp:
# a pre-planted symlink there would be truncated/opened as root.
exec 9>"$ISO_DIR/.iventoy-fetch-isos.lock"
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

hash_of() { "${1}sum" "$2" | awk '{ print $1 }'; }

# download_verify <url> <expected-hash> <dest> <size-or-empty> <algo>
download_verify() {
  local url="$1" want="$2" dest="$3" size="${4:-}" algo="${5:-sha256}"
  local part="${dest}.part"

  if [[ -f "$dest" && "$(hash_of "$algo" "$dest")" == "$want" ]]; then
    log "current: $(basename "$dest")"
    return 0
  fi
  if [[ "$DRY_RUN" == 1 ]]; then
    log "would fetch: $(basename "$dest") (${size:-unknown} bytes) <- $url $algo:${want:0:12}..."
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
  if [[ "$(hash_of "$algo" "$part")" != "$want" ]]; then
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

ISO_URL="" ISO_SHA256="" ISO_FILE="" ISO_SIZE="" ISO_ALGO="sha256"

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

fetch_freebsd() {
  local ver file hash sums
  ver="$(curl -fsSL --max-time 60 https://download.freebsd.org/releases/amd64/amd64/ISO-IMAGES/ |
    grep -oE 'href="[0-9]+\.[0-9]+/"' | sed -e 's/.*href="//' -e 's/"$//' -e 's:/$::' | sort -V | tail -n 1)"
  [[ -n "$ver" ]] || return 1
  file="FreeBSD-${ver}-RELEASE-amd64-disc1.iso"
  sums="$(curl -fsSL --max-time 60 "https://download.freebsd.org/releases/amd64/amd64/ISO-IMAGES/$ver/CHECKSUM.SHA256-FreeBSD-${ver}-RELEASE-amd64")" || return 1
  hash="$(awk -v f="$file" '$2 == "(" f ")" { print $4 }' <<<"$sums")"
  [[ -n "$hash" ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"
  ISO_URL="https://download.freebsd.org/releases/amd64/amd64/ISO-IMAGES/$ver/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_openbsd() {
  local ver file hash sums
  ver="$(curl -fsSL --max-time 60 https://cdn.openbsd.org/pub/OpenBSD/ |
    grep -oE 'href="[0-9]+\.[0-9]+/"' | sed -e 's/.*href="//' -e 's/"$//' -e 's:/$::' | sort -V | tail -n 1)"
  [[ -n "$ver" ]] || return 1
  file="install${ver/./}.iso"
  sums="$(curl -fsSL --max-time 60 "https://cdn.openbsd.org/pub/OpenBSD/$ver/amd64/SHA256")" || return 1
  hash="$(awk -v f="$file" '$2 == "(" f ")" { print $4 }' <<<"$sums")"
  [[ -n "$hash" ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"
  ISO_URL="https://cdn.openbsd.org/pub/OpenBSD/$ver/amd64/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_netbsd() {
  local vers ver file hash sums
  vers="$(curl -fsSL --max-time 60 https://cdn.netbsd.org/pub/NetBSD/ |
    grep -oE 'href="NetBSD-[0-9]+\.[0-9]+/"' | sed 's/.*NetBSD-//; s/\/"//' | sort -V -r)"
  [[ -n "$vers" ]] || return 1
  while read -r ver; do
    file="NetBSD-${ver}-amd64.iso"
    sums="$(curl -fsSL --max-time 60 "https://cdn.netbsd.org/pub/NetBSD/NetBSD-$ver/images/SHA512")" || continue
    hash="$(awk -v f="$file" '$2 == "(" f ")" { print $4 }' <<<"$sums")"
    [[ -n "$hash" ]] || continue
    ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha512"
    ISO_URL="https://cdn.netbsd.org/pub/NetBSD/NetBSD-$ver/images/$file"
    ISO_SIZE="$(remote_size "$ISO_URL")"
    return 0
  done <<<"$vers"
  return 1
}

fetch_ghostbsd() {
  local listing file ver sums hash
  listing="$(curl -fsSL --max-time 60 https://download.ghostbsd.org/releases/amd64/latest/)" || return 1
  file="$(grep -oE 'href="GhostBSD-[^"]+\.iso"' <<<"$listing" |
    sed 's/.*href="//; s/"//' | grep -v XFCE | sort -V | tail -n 1)"
  [[ -n "$file" ]] || return 1
  ver="${file#GhostBSD-}"; ver="${ver%.iso}"
  sums="$(curl -fsSL --max-time 60 "https://download.ghostbsd.org/releases/amd64/$ver/$file.sha256")" || return 1
  hash="$(awk '{ print $4 }' <<<"$sums")"
  [[ -n "$hash" ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"
  ISO_URL="https://download.ghostbsd.org/releases/amd64/$ver/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_systemrescue() {
  local url file hash
  url="$(curl -fsSL --max-time 60 https://www.system-rescue.org/Download/ |
    grep -oE 'https://fastly-cdn\.system-rescue\.org/releases/[0-9]+\.[0-9]+/systemrescue-[0-9]+\.[0-9]+-amd64\.iso' |
    head -n 1)"
  [[ -n "$url" ]] || return 1
  file="$(basename "$url")"
  hash="$(curl -fsSL --max-time 60 "${url}.sha256" | awk '{ print $1 }')"
  [[ -n "$hash" ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"; ISO_URL="$url"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_clonezilla() {
  local sums line file hash
  sums="$(curl -fsSL --max-time 60 https://clonezilla.org/downloads/stable/data/CHECKSUMS.TXT)" || return 1
  line="$(awk '/^### SHA256SUMS:/{f=1;next}/^$/{f=0} f&&/clonezilla-live-.*-amd64\.iso$/{print $1,$2;exit}' <<<"$sums")"
  [[ -n "$line" ]] || return 1
  read -r hash file <<<"$line"
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"
  ISO_URL="https://free.nchc.org.tw/clonezilla-live/stable/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

fetch_hiren() {
  local page file hash
  page="$(curl -fsSL --max-time 60 https://www.hirensbootcd.org/download/)" || return 1
  file="$(grep -oE 'HBCD_PE_x64_v[0-9.]+\.iso' <<<"$page" | sort -uV | tail -n 1)"
  hash="$(grep -oE 'id="sha256">[^<]+' <<<"$page" | head -n 1 | sed 's/.*>//')"
  [[ -n "$file" && "$hash" =~ ^[0-9a-f]{64}$ ]] || return 1
  ISO_FILE="$file"; ISO_SHA256="$hash"; ISO_ALGO="sha256"
  ISO_URL="https://www.hirensbootcd.org/files/$file"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

# UBCD bot-blocks scrapers (Cloudflare), so version+hash are pinned
# here; bump both when a new UBCD releases. Mirrors rot — first
# mirror answering HEAD wins.
UBCD_FILE="ubcd539.iso"
UBCD_SHA256="054c6d41cfe169de8ca93a084612793ecdacb401fb827b174d155966289f6f1b"
fetch_ubcd() {
  local m
  ISO_URL=""
  for m in \
    "https://mirror.lyrahosting.com/ubcd/$UBCD_FILE" \
    "https://mirror.clientvps.com/ubcd/$UBCD_FILE" \
    "https://mirror.koddos.net/ubcd/$UBCD_FILE" \
    "https://archive.org/download/ubcd539_202507/$UBCD_FILE"; do
    if curl -fsSI --max-time 30 "$m" >/dev/null 2>&1; then
      ISO_URL="$m"
      break
    fi
  done
  [[ -n "$ISO_URL" ]] || return 1
  ISO_FILE="$UBCD_FILE"; ISO_SHA256="$UBCD_SHA256"; ISO_ALGO="sha256"
  ISO_SIZE="$(remote_size "$ISO_URL")"
}

# MemTest86+ ships as .iso.zip (checksum covers the zip); unzip the
# single inner memtest.iso and store it under a versioned name.
run_memtest() {
  local name="memtest86plus" tag ver zipfile want dest zipdest
  tag="$(curl -fsSL --max-time 60 https://api.github.com/repos/memtest86plus/memtest86plus/releases/latest |
    jq -r '.tag_name')" || tag=""
  if [[ -z "$tag" || "$tag" == "null" ]]; then
    log "FAILED $name: cannot resolve latest release"
    FAILED+=("$name")
    return 0
  fi
  ver="${tag#v}"
  zipfile="mt86plus_${ver}_x86_64.iso.zip"
  dest="$ISO_DIR/mt86plus_${ver}_x86_64.iso"
  if [[ -f "$dest" ]]; then
    log "current: $(basename "$dest")"
    if [[ "$DRY_RUN" != 1 ]]; then
      cleanup_old "$dest" "$ISO_DIR"/mt86plus_*.iso
    fi
    return 0
  fi
  want="$(curl -fsSL --max-time 60 "https://memtest.org/download/${tag}/sha256sum.txt" |
    awk -v f="${tag}/${zipfile}" '$2 == f { print $1 }')"
  if [[ -z "$want" ]]; then
    log "FAILED $name: cannot resolve checksum"
    FAILED+=("$name")
    return 0
  fi
  if [[ "$DRY_RUN" == 1 ]]; then
    log "would fetch: $(basename "$dest") <- https://memtest.org/download/${tag}/${zipfile} sha256:${want:0:12}... (unzipped)"
    return 0
  fi
  zipdest="$ISO_DIR/.cache-${zipfile}"
  if download_verify "https://memtest.org/download/${tag}/${zipfile}" "$want" "$zipdest" "" "sha256"; then
    if unzip -p "$zipdest" >"$dest.part" && [[ -s "$dest.part" ]]; then
      mv -f "$dest.part" "$dest"
      log "installed: $(basename "$dest")"
      cleanup_old "$dest" "$ISO_DIR"/mt86plus_*.iso
    else
      log "FAILED $name: unzip failed"
      FAILED+=("$name")
      rm -f "$dest.part"
    fi
  else
    log "FAILED $name: download/verify failed for $zipfile"
    FAILED+=("$name")
  fi
  rm -f "$zipdest"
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
  ISO_URL="" ISO_SHA256="" ISO_FILE="" ISO_SIZE="" ISO_ALGO="sha256"
  if ! "$discover"; then
    log "FAILED $name: cannot resolve latest release"
    FAILED+=("$name")
    return 0
  fi
  if download_verify "$ISO_URL" "$ISO_SHA256" "$ISO_DIR/$ISO_FILE" "$ISO_SIZE" "$ISO_ALGO"; then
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
run_one freebsd fetch_freebsd "$ISO_DIR"/FreeBSD-*-RELEASE-amd64-disc1.iso
run_one openbsd fetch_openbsd "$ISO_DIR"/install*.iso
run_one netbsd fetch_netbsd "$ISO_DIR"/NetBSD-*-amd64.iso
run_one ghostbsd fetch_ghostbsd "$ISO_DIR"/GhostBSD-*.iso
run_one systemrescue fetch_systemrescue "$ISO_DIR"/systemrescue-*-amd64.iso
run_one clonezilla fetch_clonezilla "$ISO_DIR"/clonezilla-live-*-amd64.iso
run_one hiren fetch_hiren "$ISO_DIR"/HBCD_PE_x64_*.iso
run_one ubcd fetch_ubcd "$ISO_DIR"/ubcd*.iso
run_memtest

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
