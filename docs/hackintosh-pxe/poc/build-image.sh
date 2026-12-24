#!/usr/bin/env bash
# One-Shot-Image: GPT mit einer FAT32-ESP — OpenCore-EFI aus dem
# hackintosh-h110-Checkout + BaseSystem.dmg/.chunklist im ESP-Root
# (Picker findet den Installer darueber; QEMU-verifiziert, s.
# architecture.md §9 — ersetzt den frueheren FAT32-p2-Ansatz aus §4).
# Usage: build-image.sh [efi-src] [recovery-dir] [out.img]
# Defaults: ../hackintosh-h110/{EFI,installer} relativ zum Repo-Root.
# Debug-Target wird im Image auf 0 gepatcht: die h110-Config nutzt
# Target=67 (File-Log) — auf der RO-ESP haelt OpenCore sonst an
# (architecture.md §4.3). Serien bleiben unveraendert aus der Quelle.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
EFI_SRC="${1:-$REPO_ROOT/../hackintosh-h110/EFI}"
REC_DIR="${2:-$REPO_ROOT/../hackintosh-h110/installer}"
OUT="${3:-$(dirname "${BASH_SOURCE[0]}")/disk.img}"
[ -f "$EFI_SRC/OC/config.plist" ] || { echo "EFI source not found: $EFI_SRC (expected ../hackintosh-h110 checkout)" >&2; exit 1; }
[ -f "$REC_DIR/BaseSystem.dmg" ] || { echo "recovery not found: $REC_DIR/BaseSystem.dmg" >&2; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# --- patched EFI copy: RO-safe debug config for network boot ---
mkdir -p "$WORK/efi"
cp -r "$EFI_SRC"/. "$WORK/efi/"
python3 - "$WORK/efi/OC/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
cfg = plistlib.load(open(p, "rb"))
cfg["Misc"]["Serial"]["Init"] = True   # UART output (headless verify)
cfg["Misc"]["Debug"]["Target"] = 0     # RO ESP: no file log (arch §4.3)
plistlib.dump(cfg, open(p, "wb"), sort_keys=False)
print("patched: Serial.Init=true, Debug.Target=0")
PY
rm -rf "$WORK/efi/OC/Resources"

# --- single FAT32 ESP: EFI + BaseSystem at root ---
truncate -s 1152M "$WORK/esp.img"
mkfs.fat -F 32 -s 1 -n EFI "$WORK/esp.img" >/dev/null
mcopy -s -i "$WORK/esp.img" "$WORK/efi" ::/
mcopy -i "$WORK/esp.img" "$REC_DIR/BaseSystem.dmg" ::/
mcopy -i "$WORK/esp.img" "$REC_DIR/BaseSystem.chunklist" ::/

truncate -s 1154M "$OUT"
sgdisk -Z "$OUT" >/dev/null
sgdisk -n 1:2048:+2359296 -t 1:EF00 -c 1:EFI "$OUT" >/dev/null
dd if="$WORK/esp.img" of="$OUT" bs=1M seek=1 conv=notrunc status=none
sgdisk -v "$OUT"
echo "== ESP =="; mdir -i "$OUT"@@1048576 ::/ ::/EFI ::/EFI/OC | head -30
