# Hackintosh-PXE — Phase-1-Architekturbericht

Stand: 2026-12-23 · Host: `mireo` (10.8.0.1, LAN `br0` 10.8.0.0/24) ·
Ziel-Client: ASRock X99X Killer / i7-6800K / RX 6600 XT (smolkitten, Intel I218-V,
MAC `d0:50:99:95:7b:13`) · macOS Sequoia 15 · OpenCore 1.0.8

Arbeitsweise: 6 parallele Audit-Agents (A Infrastruktur, B PXE/iPXE-Machbarkeit,
C OpenCore, D NixOS-Moduldesign, E CLI/Storage, F Testing/Security), alle
read-only; Synthese + PoC durch Lead. Quellen je Agent im Repo (file:line) bzw.
iPXE-/OpenCore-Upstream-Doku.

## 1. Ist-Zustand auf mireo (Agent A, live verifiziert)

| Ist | Beleg |
|---|---|
| dnsmasq = alleiniger DHCP/DNS/RA auf `br0` (`dhcp-authoritative`, Pool .100–.199), **kein** `dhcp-boot`, kein TFTP | `data/hosts/mireo/settings.nix:274-383`, live `dnsmasq.conf` |
| **iVentoy** ist der aktive PXE-Provider (ProxyNet: UDP 67-Snoop → 4011, TFTP 69, Boot-HTTP 16000) | `modules/nixos/iventoy.nix:70-99`, `data/hosts/mireo/services.nix:567-569`, live `active` |
| Pixiecore ist **deaktiviert** (`enable = false`, ersetzt durch iVentoy; beide beanspruchen 4011+69) | `settings.nix:510-513` — AGENTS.md-Aussage „Pixiecore PXE" ist **stale** |
| Caddy `:80` mit vHost `http://10.8.0.1/boot/*` → `/data/pxe` (live 200, Inhalt vom 2026-10-10) | `settings.nix:664-672` |
| **`/data` (7 TB) ist seit 2026-11-28 offline**; `/data/pxe` liegt auf Rootfs, **82 G frei (82 % belegt)** | `settings.nix:886-890`, `hosts/mireo/optional-data.nix` |
| Firewall: `br0` ist `trustedInterfaces` → LAN-`allowed*Ports` nur Doku; Durchsetzung nur via Bind + nftables-Drops | `settings.nix:160`, `iventoy.nix:76-89` |
| `hosts/pxe-desktop/` (NixOS-Xfce-Kexec-Image) existiert, ist aber gegen iVentoy-TFTP **gebrochen** (TFTP-GRUB-Schritt) | `hosts/pxe-desktop/boot.nix:17-22`, `menu.ipxe:18-22` |
| Secure Boot (Lanzaboote) nur auf p53; sops-nix (`lucy.secrets`) ist der Secret-Weg | `modules/nixos/sops.nix`, `flake.nix:55-58` |

**Konflikt-Kern:** Ein neuer Bootfile-Provider darf weder dnsmasq ändern noch
parallel zu iVentoy auf UDP 67/69/4011 antworten. Es muss **genau einen**
ProxyDHCP-Owner geben. iVentoy deaktivieren (Flip wie beim Pixiecore-Rollback,
`settings.nix:510-512`) oder iVentoy-PXE für die Ziel-MAC gar nicht nutzen.

## 2. Machbarkeit: OpenCore vollständig über Netzwerk (Agent B + PoC §4)

| Ansatz | UEFI-Sichtbarkeit OC/Recovery | Bewertung |
|---|---|---|
| **A. HTTP-`sanboot` GPT-Image** | BlockIo→Partition→FAT wie lokale Platte; OC+Recovery-Partition sichtbar | ✅ **im PoC bewiesen** (§4). Kein Daemon, statische Datei, Caddy kann Range/HEAD. RO per Konstruktion (kein Write-Pfad). |
| **B. iSCSI-`sanboot` RO-LUN** | identisch zu A, persistente Session (schneller bei Recovery) | Machbar (`services.target`/LIO deklarativ vorhanden), aber saveconfig-Shape-Handling + CHAP-Secret-im-Skript-Problem (F/T6). Eskalation falls HTTP-Range-Latenz stört. |
| C. iPXE-FlatFS-Chain-Hack (`imgfetch` alle OC-Dateien) | OC nur mit exakt benannten Vorab-Images; Recovery braucht trotzdem SAN | Fragil, abgelehnt. |
| D. `chain OpenCore.efi` direkt | Schlägt fehl: kein `config.plist` im iPXE-FlatFS-Root | Abgelehnt (Quellenbeleg OC `OcLocateFileSystem`). |
| E. memdisk/ElTorito/RAMDISK-UEFI | existiert unter UEFI nicht (kein RAM-BlockIo-SAN in iPXE) | Abgelehnt. |

Erststufe ist `snp.efi` (Firmware-SNP, Repo-Präzedenz Pixiecore `settings.nix:488-538`
und `pxe-desktop/boot.nix:31`), nicht `undionly.kpxe` (BIOS) und nicht `ipxe.efi`
(nativer Treiber klemmt am Firmware-SNP-Eigentum). DHCP-Tags: `client-arch=7`
(UEFI x64), Userclass `iPXE` (175) für Zweitstufe, MAC-Tag pro Profil.

Secure Boot: nixpkgs-iPXE und OpenCore sind unsigniert → Client braucht
Secure Boot **aus** (ASRock-Setup dokumentieren; p53-Lanzaboote-Erfahrung hilft
für signiertes iPXE als Phase-2-Härtung, bricht aber Apples `boot.efi`).

## 3. Empfohlene Zielarchitektur (vor Phase 3 zu bestätigen)

1. **ProxyDHCP:** Eigene dnsmasq-Proxy-Instanz (`port=0`, `dhcp-range=…,proxy`,
   `dhcp-boot` je MAC-Tag → `<profil>.efi` per TFTP von `10.8.0.1`;
   Haupt-dnsmasq unangetastet, `enable-tftp` dort aus — Pin aus
   `tests/default.nix:612-617` bleibt wahr). Aktivierung nur zusammen mit
   `lucy.services.iventoy.enable = false` (Flip, Rollback dokumentiert).
   Agent D begründet (A) gegen (B) Haupt-dnsmasq-Erweiterung (Blast Radius
   LAN-DHCP) und (C) Koexistenz (Race).
2. **Bootkette pro Profil:** UEFI-PXE → `snp.efi` (embedded Skript, per-Profil-
   Build wie Pixiecore-Präzedenz) → `dhcp` → `sanboot --filename \EFI\OC\OpenCore.efi
   http://10.8.0.1:8080/<profil>/disk.img` → OpenCore-Picker → Recovery.
   Unbekannte MAC: Fallback-Skript ohne SAN-Zugriff, `exit` → Firmware bootet lokal.
3. **Transport:** Primär **HTTP-sanboot** (PoC-bewiesene Dateien, RO, Caddy
   `file_server` mit Range; VHost `hackintosh.home.arpa` + `@client remote_ip`
   auf die reservierte Client-IP, nur `br0`-Bind, **kein** globaler Port-Eintrag).
   `bootMode = "iscsi"` bleibt als Option im Modul-Contract (LIO-RO-LUN, CHAP
   pro Host aus sops, IQN-ACL auf genau einen Initiator, Portal nur
   `10.8.0.1:3260`) — Aktivierung erst nach eigenem VM-Test (Gate §6).
4. **Image:** GPT-Datei pro Profil = p1 ESP FAT32 256 MiB (Minimal-EFI 6,7 MiB
   ohne Canopy/Resources/Atheros, Agent C) + p2 **HFS+** mit
   `BaseSystem.dmg`+`.chunklist` im Root (FAT32-p2 wird vom Picker **nicht**
   als Base System erkannt — PoC-Befund §4; HFS+-Befüllung ohne Root ist
   Impl-Gate, s. §6). `ScanPolicy=0` v1 behalten. **`Debug/Target=0` im
   PXE-Profil** (File-Log auf RO-SAN = Halt, §4) — für Debug-Image separat.
5. **NixOS-Modul:** `lucy.services.hackintoshPxe` (Repo-Namespace, nicht
   `services.hackintosh-pxe`) in **einer** Datei `modules/nixos/hackintosh-pxe.nix`
   + Options-Submodule in `modules/nixos/lucy-services.nix` + Aggregator-Zeile
   (Agent D, iventoy/woodpecker-Muster). Aktivierung in
   `data/hosts/mireo/services.nix`. Alle Units mit br0-Bindung
   (`bindsTo`/`after` wie iVentoy) + Mount-Guard, solange `/data` der Default ist.
6. **Storage:** `/data/hackintosh/{profiles,images,recovery,releases,logs}`
   (Agent E; Recovery einmalig, Images immutable + `current.img`-Symlink,
   Serials nur in `profiles/<name>/serials.json` 0600 auf mireo, **nie** im Git;
   Template-`config.plist` mit Platzhaltern, Injektion erst beim Build).
   Bis zur `/data`-Rückkehr: Root-Override möglich, Platzwächter im CLI-Build.
7. **CLI:** `hackintosh-pxe` Python-stdlib (`scripts/hackintosh-pxe.py` +
   `pkgs/hackintosh-pxe`), Befehle `list/status/profile list|validate|build|show/
   image list|verify/recovery status/logs`, `--json`, Exit-Codes, Serial-Redaction
   in allen Ausgaben/Logs (Agent E).

## 4. PoC-Ergebnis (Phase 2, lokal QEMU/OVMF — keine mireo-Änderungen)

Skripte: `poc/build-image.sh`, `poc/range-server.py`, `poc/ipxe-poc.nix`,
`poc/run-qemu.sh`, `poc/qmp.py`, `poc/ppm2png.py`; Bilder in `poc/evidence/`.

**Gelaufene Kette (erfolgreich):**

```text
OVMF "Start PXE over IPv4" (QEMU-usernet DHCP/TFTP, e1000, MAC 52:54:00:12:34:56)
→ snp.efi (iPXE 2.0.0, embedded Script) "Configuring (net0 …) ok"
→ Registered SAN device 0x80
→ Booting \EFI\OC\OpenCore.efi from SAN device 0x80   (HTTP-Range-GETs auf disk.img)
→ OpenCore Boot Menu (REL-108-2026-09-27)  "* 1. EFI"   [evidence/screen-pxe2.png]
```

**Kontrolle:** Dieselbe `disk.img` lokal als IDE-Platte gebootet zeigt denselben
Picker (`evidence/screen-local.png`) — Image und EFI sind valide.

**Drei harte Befunde (alle reproduziert):**

1. **`sanboot` statt `sanhook+exit`:** `sanhook` + `exit` lässt die Firmware in
   eine Boot-Schleife fallen (sie bootet erneut die PXE-Stufe). Nur `sanboot`
   (iPXE lädt `OpenCore.efi` selbst per BlockIo) erreicht den Picker.
2. **Keine lokale ESP neben iPXE:** Liegt iPXE selbst auf einer lokalen
   FAT-Platte, wählt OpenCore dessen Volume als StorageRoot →
   `OC: Driver OpenRuntime.efi at 0 cannot be found`. Im echten PXE-Flow
   (iPXE per TFTP geliefert, keine lokale Platte) tritt das nicht auf — die
   PXE-Stufe muss also per DHCP/TFTP kommen, nicht per USB/Platte.
3. **Read-only-SAN ⇒ `Debug/Target=0`:** Mit File-Logging (`Target=67`) haltet
   OpenCore auf RO-ESP mit `OCL: There is no place to write log file to`.
   Das PXE-Profil braucht `Target=0` (Debug nur über separates Image/Serial).

**Nicht bewiesen:** Recovery-Erreichbarkeit unter HFS+ (FAT32-p2 wird vom
Picker ignoriert, s. Gate), iSCSI-Variante, echtes I218-V-UEFI-Verhalten,
Boot auf smolkitten (CSM-aus-Falle für Legacy-Fedora beachten, Agent F/C7).

## 5. Sicherheit (Agent F, verdichtet)

- Serien (`config.plist`) liegen im HTTP-Image: Auslieferung nur per
  IP-restringiertem Caddy-VHost (`remote_ip` = reservierte Client-IP) + `br0`-Bind;
  **niemals** auf TFTP (dort nur `snp.efi` + generische Skripte ohne Secret).
  MAC-Pfade sind kein Schutz (MAC ist Broadcast).
- iSCSI (falls aktiviert): RO-LUN, CHAP pro Host aus sops (`/run/secrets`,
  nie Store), IQN-ACL exakt ein Initiator, Portal nur `10.8.0.1:3260`,
  nftables-Source-Drop ergänzend. **Nie** global/`0.0.0.0`.
- Fail-closed bei unbekannter MAC; genau ein ProxyDHCP-Owner (Assertion);
  DHCP-Reservierung smolkitten→10.8.0.122 anlegen.
- Secure Boot am Client aus = dokumentiertes Restrisiko (Phase-2-Härtung:
  sbctl-signiertes iPXE evaluieren).
- Keine Serien/Secrets im Git (nur Key-Namen), Logs redacted, lokale Platten
  werden nie automatisch formatiert (Install-Ziel manuell im Installer).

## 6. Offene Gates / Entscheidungen vor Phase 3

1. **iVentoy-Flip:** PXE-Provider-Wechsel (generisches ISO-PXE geht verloren,
   netboot.xyz via eigenes `bootMode="installer"`-Profil abbilden?) — bewusste
   Entscheidung, kein stiller Flip.
2. **HFS+-Befüllung** für p2 ohne Root in der Nix-Sandbox (`hfsprogs` hat nur
   `mkfs.hfsplus`): Loop-Mount im Build-Service (`profile build` mit Capability)
   vs. `guestfish` vs. einmalig in macOS-QEMU erzeugtes Blob. Blockiert
   „Recovery erreichbar" (DoD-5), nicht den Picker-PoC.
3. **`/data` offline:** Modul-Default `/data/hackintosh` nur mit Mount-Guard;
   Aktivierung sinnvoll erst nach Platten-Rückkehr (oder `/var/lib`-Staging
   mit Symlink, Agent D §8.2).
4. **dnsmasq-Proxy-Syntax + iPXE-per-Profil-Builds** im VM-Test verifizieren
   (Agent D §7, Agent F Stufe B: OVMF-Client + Stub-EFI-Marker).
5. **iSCSI-saveconfig-Shape** gegen `targetcli`-Referenzoutput verifizieren,
   falls `bootMode=iscsi` aktiviert wird.
6. Namespace-Festlegung `lucy.services.hackintoshPxe` (empfohlen) bestätigen.

## 7. Teststufen (Agent F)

- **A Eval/Unit:** Modul-Assertions (MAC, Firewall-nur-br0, RO/CHAP-ACL,
  kein Secret-Literal, genau ein Proxy-Owner) + `checkHackintoshPxe` in
  `tests/default.nix` (Muster `checkIventoy`). `check-light` sieht nur Eval —
  harte Invarianten als Modul-`assertions`.
- **B VM:** Server-VM + OVMF-e1000-Client, Stub-EFI statt OpenCore;
  unbekannte MAC, falsches CHAP/IQN, RO-Nachweis, WAN-Isolation,
  mireo-Dienste unversehrt (inkl. fehlendes `/data`).
- **C Hardware (smolkitten):** CSM aus ( sonst maskiert Legacy-Boot jeden
  Fehler), I218-V-PXE, OpenCore-Picker-Foto, Recovery bis Installer,
  Installation auf lokale SSD, Fallback lokaler Boot bei gestopptem Server,
  Negativtest fremdes Gerät, Listener-Diff vorher/nachher.

## 8. Phasenplan ab hier

- **Phase 3:** NixOS-Modul (Agent-D-Entwurf) + Eval-Tests; iVentoy-Flip erst
  nach Gate-1-Entscheidung, default `enable=false` im Modul-Default-Pfad.
- **Phase 4:** Profil-Image-Build (HFS+-Gate lösen), Sequoia-Recovery einmalig
  unter `recovery/` (Hash-Pin), VM-Test Stufe B.
- **Phase 5:** CLI `hackintosh-pxe` (Agent-E-Spezifikation).
- **Phase 6:** Sicherheits-Audit + übrige Doku (`installation.md`,
  `network-boot.md`, `opencore.md`, `macos-sequoia.md`, `profile-management.md`,
  `troubleshooting.md`, `security.md`).
- **Phase 7:** Integration auf mireo nach Gates in §6, HW-Test Stufe C auf
  smolkitten, Abnahme gegen DoD (Pixiecore-Klausel korrigiert: Status quo =
  deaktiviert bleibt, iVentoy-Ersatz funktionsgleich dokumentiert).

## 9. One-Shot-Entscheidung (2026-12-23)

Zweck ist nur die einmalige macOS-Installation auf smolkitten — danach
wird PXE nicht weiterbetrieben. Phasen 3–5 (NixOS-Modul, Profil-Image-
Build als Service, CLI) werden dafür **nicht** gebaut. Lieferweg ist
der PoC-Stand auf der echten Config:

- `poc/build-image.sh` baut ohne Args aus `../hackintosh-h110/{EFI,installer}`
  (Repo-Root-relativ) ein GPT-Image mit **einer** FAT32-ESP: EFI +
  `BaseSystem.dmg`/`.chunklist` im ESP-Root (ersetzt das FAT32-p2-Layout
  aus §4; Picker-Sichtbarkeit per QEMU-Lokalboot verifiziert). Einzige
  Patch-Änderung: `Misc/Debug/Target=0` (RO-ESP, §4.3) +
  `Serial/Init=true` für Headless-Verifikation. Serien werden **nicht**
  ins dotfiles-Git kopiert — die Quelle bleibt der h110-Checkout.
- `poc/ipxe-poc.nix` sanbootet per Default von Caddy auf mireo:
  `http://10.8.0.1/boot/hackintosh/disk.img` (= `/data/pxe/hackintosh/`
  auf mireos Rootfs, §1 — bis zur `/data`-Rückkehr dort ablegen).
- Manuelle mireo-Schritte (kein Modul): `disk.img` nach
  `/data/pxe/hackintosh/` kopieren, `snp.efi` als iVentoy-Bootfile
  eintragen (genau ein ProxyDHCP-Owner bleibt iVentoy, §1/§6.1), an
  smolkitten BIOS-Checkliste aus dem h110-README (CSM aus, Secure Boot
  aus, Above-4G an), Kabel in Intel-I218-V, PXE-Boot (F11/F12).
- Nach der Installation wird die h110-EFI auf die ESP der SanDisk-SSD
  kopiert und lokal gebootet (h110-README Schritt 5) — die
  Netzwerk-EFI ist danach totes Inventar und wird nicht gepflegt.
