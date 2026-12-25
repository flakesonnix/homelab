# macOS-Dualboot auf p53 (nativ, nvme0n1) — Staging via QEMU

Entscheidung 2026-12-25: **kein** dauerhaftes VM-/vfio-Setup
(Specialisation `osx-kvm` aus Commit `06e1dc0` wieder entfernt).
Stattdessen: macOS einmalig per QEMU auf die physische
970 EVO Plus installieren, dann nativ per OpenCore von deren
eigener ESP booten (echtes Dualboot neben NixOS).

Hardware: 970 EVO Plus 2TB (`S4J4NX0W556764X`, PCI `02:00.0`,
nvme0n1) = macOS-Platte, leer. Systemplatte 990 PRO
(`S6Z2NU0XA02320R`, nvme1n1, NixOS) bleibt unverändert.
Secure Boot ist aktuell **disabled** → un-signiertes OpenCore
bootet ohne sbctl-Signatur (bei späterem Re-Enable müsste
OpenCore.efi signiert/enrollt werden).

## 1. Per QEMU auf die physische Platte installieren

Voraussetzungen in `~/OSX-KVM`: Checkout, `BaseSystem.dmg` →
`BaseSystem.img` (dmg2img), `OpenCore/OpenCore.qcow2`,
`OVMF_CODE_4M.fd`, `OVMF_VARS-1920x1080.fd`.

```sh
sudo ~/OSX-KVM/boot-install-nvme0.sh   # Skript prüft by-id -> nvme0n1
```

Das Skript ist upstream `OpenCore-Boot.sh` mit einer Änderung:
Die macOS-Platte ist kein qcow2 mehr, sondern die echte nvme0n1
als Roh-Backend hinter einem emulierten NVMe-Controller
(`-device nvme,drive=MacHDD,serial=Samsung970EVO`).
Grafik emuliert (`vmware-svga`, Fenster auf dem Host-Desktop).

Im Installer: Festplattendienstprogramm → physische Samsung
(970, 2 TB) → GUID/APFS löschen → macOS dort installieren.
**Warnung:** Das löscht die 970 komplett — vorher `lsblk -o NAME,MODEL,SERIAL`
prüfen (Ziel = `S4J4NX0W556764X`, nie die 990 PRO).

## 2. Native EFI-Files auf die ESP kopieren

Der Installer legt selbst eine ESP (FAT32) auf nvme0n1 an.
Danach unter NixOS die OpenCore-EFI (aus `~/OSX-KVM/OpenCore/EFI`)
dort ablegen — das macht aus der VM-installierten Platte ein
nativ bootfähiges System:

```sh
sudo mkdir -p /mnt/mac-efi
sudo mount /dev/nvme0n1p1 /mnt/mac-efi        # Index ggf. anpassen (lsblk)
sudo cp -r ~/OSX-KVM/OpenCore/EFI /mnt/mac-efi/
sudo mkdir -p /mnt/mac-efi/EFI/BOOT
sudo cp /mnt/mac-efi/EFI/OC/OpenCore.efi /mnt/mac-efi/EFI/BOOT/BOOTX64.EFI
sudo umount /mnt/mac-efi
```

Vor dem ersten nativen Boot in der kopierten `config.plist`
(`DeviceProperties > Add > PciRoot(0x0)/Pci(0x2,0x0)`) fürs
interne Panel `AAPL,ig-platform-id` = `09009B3E` setzen
(Coffee-Lake-mobil; **kein** device-id-Spoof, `0x3e9b` ist nativ).

Boot: Firmware-Bootmenü (F12 beim Lenovo-Splash) → Eintrag der
970 EVO / OpenCore wählen. NixOS-Boot über lanzaboote bleibt
unverändert der Default-Eintrag.

## 3. Bekannte Baustellen nach der Installation

- **Helligkeit:** Für Coffee-Lake-Laptops fehlt typischerweise
  SSDT-PNLF (Backlight) in der OpenCore-EFI — ohne sie ist das
  Panel dunkel/nicht regelbar.
- **USB-Ports:** `USBPorts.kext` im Upstream-EFI ist generisch;
  für die P53-Ports ggf. eigenes USB-Mapping nötig (sonst
  Port-Limit-/Funktionsprobleme an TB3/USB).
- **Audio:** AppleALC-Layout für den P53-Codec prüfen; emulierte
  HDA der VM-Zeit ist dann weg (native Onboard-HDA `00:1f.3`).
- **iMessage/SMBIOS:** Seriennummern im `config.plist`-SMBIOS
  (iMac19,1) vor Produktivnutzung mit `genSMBIOS` personalisieren.
- **Suspend:** In der Specialisation entfällt das Thema; nativer
  macOS-Sleep auf dem P53 kann per RestrictEvents/SSDT nacharbeiten.
