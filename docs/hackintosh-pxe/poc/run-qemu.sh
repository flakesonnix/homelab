#!/usr/bin/env bash
# $1 label, $2 boot-esp-img (or "local"), $3 seconds
set -u
cd /tmp/opencode/poc
rm -f OVMF_VARS-poc.fd qmp.sock; cp /nix/store/6jq9jmkhsg1swfyrnf2shnqzrkmfzlgv-OVMF-202602-fd/FV/OVMF_VARS.fd OVMF_VARS-poc.fd; chmod +w OVMF_VARS-poc.fd
if [ "$2" = local ]; then DRIVE="-drive format=raw,if=ide,index=0,file=/tmp/opencode/poc/disk.img"; else DRIVE="-drive format=raw,if=ide,index=0,file=$2"; fi
qemu-system-x86_64 -m 4096 -machine q35 -cpu max -vga std -display none -serial file:/tmp/opencode/poc/serial-$1.log -qmp unix:/tmp/opencode/poc/qmp.sock,server,nowait -nic user,model=e1000 -drive if=pflash,format=raw,readonly=on,file=/nix/store/6jq9jmkhsg1swfyrnf2shnqzrkmfzlgv-OVMF-202602-fd/FV/OVMF_CODE.fd -drive if=pflash,format=raw,file=/tmp/opencode/poc/OVMF_VARS-poc.fd $DRIVE -boot order=c >qemu-$1.out 2>&1 &
PID=$!; sleep "$3"; nix-shell -p python3 --run "python3 /tmp/opencode/poc/qmp.py /tmp/opencode/poc/qmp.sock /tmp/opencode/poc/screen-$1.ppm" >/dev/null 2>&1; sleep 1; kill $PID 2>/dev/null; wait $PID 2>/dev/null; nix-shell -p python3 --run "python3 /tmp/opencode/poc/ppm2png.py /tmp/opencode/poc/screen-$1.ppm /tmp/opencode/poc/screen-$1.png"; echo "=== serial-$1 ==="; cat serial-$1.log
