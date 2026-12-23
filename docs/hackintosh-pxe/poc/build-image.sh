#!/usr/bin/env bash
# PoC: GPT disk image = ESP(FAT32, OpenCore EFI) + Install(FAT32, BaseSystem.*)
# Usage: build-image.sh <efi-src> <recovery-dir> <out.img>
set -euo pipefail
EFI_SRC="$1"; REC_DIR="$2"; OUT="$3"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# --- patched EFI copy: serial debug for headless PoC verification ---
mkdir -p "$WORK/efi"
cp -r "$EFI_SRC"/. "$WORK/efi/"
python3 - "$WORK/efi/OC/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
cfg = plistlib.load(open(p, "rb"))
cfg["Misc"]["Serial"]["Init"] = True          # UART output (PoC verification only)
cfg["Misc"]["Debug"]["Target"] = 67           # already serial+file in our config
plistlib.dump(cfg, open(p, "wb"), sort_keys=False)
print("patched serial-init")
PY
rm -rf "$WORK/efi/OC/Resources"

# --- partition slices ---
truncate -s 256M "$WORK/esp.img"
mkfs.fat -F 32 -s 1 -n EFI "$WORK/esp.img" >/dev/null
mcopy -s -i "$WORK/esp.img" "$WORK/efi" ::/

truncate -s 1536M "$WORK/rec.img"
mkfs.fat -F 32 -s 1 -n Install "$WORK/rec.img" >/dev/null
mcopy -i "$WORK/rec.img" "$REC_DIR/BaseSystem.dmg" ::/
mcopy -i "$WORK/rec.img" "$REC_DIR/BaseSystem.chunklist" ::/

# --- GPT image: p1 @1MiB EF00(EFI), p2 @257MiB 0700(Install) ---
truncate -s 1794M "$OUT"
sgdisk -Z "$OUT" >/dev/null
sgdisk -n 1:2048:+524288 -t 1:EF00 -c 1:EFI "$OUT" >/dev/null
sgdisk -n 2:526336:+3145728 -t 2:0700 -c 2:Install "$OUT" >/dev/null
dd if="$WORK/esp.img" of="$OUT" bs=1M seek=1 conv=notrunc status=none
dd if="$WORK/rec.img" of="$OUT" bs=1M seek=257 conv=notrunc status=none
sgdisk -v "$OUT"
echo "== ESP =="; mdir -i "$OUT"@@1048576 ::/EFI ::/EFI/OC | head -20
echo "== Install =="; mdir -i "$OUT"@@269484032 ::/
