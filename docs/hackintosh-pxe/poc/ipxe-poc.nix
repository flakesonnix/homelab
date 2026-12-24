# iPXE (snp.efi) mit eingebettetem Skript: DHCP -> sanboot OpenCore
# vom HTTP-Image. Default-URL = Caddy auf mireo (/data/pxe, s.
# architecture.md §9); fuer QEMU-usernet z. B.
# sanbootUrl = "http://10.0.2.2:18080/disk.img" uebergeben.
{
  pkgs,
  sanbootUrl ? "http://10.8.0.1/boot/hackintosh/disk.img",
}:
let
  embedScript = pkgs.writeText "hackintosh-boot.ipxe" ''
    #!ipxe
    dhcp net0 || goto shell
    sanboot --filename \EFI\OC\OpenCore.efi ${sanbootUrl} || goto shell
    goto shell
    :shell
    shell
  '';
in
pkgs.ipxe.override {
  inherit embedScript;
  enableDefaultPlatformTargets = false;
  additionalTargets = {
    "bin/undionly.kpxe" = null;
    "bin-x86_64-efi/snp.efi" = null;
  };
  firmwareBinary = "snp.efi";
}
