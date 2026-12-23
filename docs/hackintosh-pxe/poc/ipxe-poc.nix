# PoC iPXE (snp.efi) mit eingebettetem Skript: DHCP (QEMU-usernet) -> HTTP-sanboot.
{ pkgs }:
let
  embedScript = pkgs.writeText "poc-boot.ipxe" ''
    #!ipxe
    dhcp net0 || goto shell
    sanhook http://10.0.2.2:18080/disk.img || goto shell
    exit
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
