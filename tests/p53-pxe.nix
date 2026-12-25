{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  menu = builtins.readFile ../hosts/pxe-desktop/menu.ipxe;
  crypttab = cfg.environment.etc."crypttab".text or "";
  tmpfiles = lib.concatStringsSep "\n" cfg.systemd.tmpfiles.rules;
in
assert lib.assertMsg (
  !(cfg.fileSystems ? "/mnt/data")
  && !(lib.hasInfix "/mnt/data" tmpfiles)
  && !(lib.hasInfix "0a324dbc-b3f0-4e32-95b2-314f21ce3fbf" crypttab)
  && !(lib.hasInfix "/etc/cryptsetup-keys.d/data.key" crypttab)
) "p53 must not mount /mnt/data (LUKS data disk retired on this host)";
assert lib.assertMsg
  (
    lib.hasInfix "sanboot --filename \\EFI\\OC\\OpenCore.efi http://10.8.0.1/boot/oc/disk-p53.img" menu
    && lib.hasInfix "sanboot --filename \\EFI\\OC\\OpenCore.efi http://10.8.0.1/boot/oc/disk-p53-oc.img" menu
    && !(lib.hasInfix "imgfetch http://10.8.0.1/boot/oc/esp-p53" menu)
    && !(lib.hasInfix "chain esp" menu)
  )
  "PXE menu must HTTP-sanboot the P53 GPT OpenCore images, not chain BOOTX64.efi from the iPXE FlatFS";
pkgs.runCommand "p53-pxe-check" { } ''
  grep -F 'sanboot --filename \EFI\OC\OpenCore.efi http://10.8.0.1/boot/oc/disk-p53.img' ${./../hosts/pxe-desktop/menu.ipxe}
  grep -F 'sanboot --filename \EFI\OC\OpenCore.efi http://10.8.0.1/boot/oc/disk-p53-oc.img' ${./../hosts/pxe-desktop/menu.ipxe}
  ! grep -F 'imgfetch http://10.8.0.1/boot/oc/esp-p53' ${./../hosts/pxe-desktop/menu.ipxe}
  touch "$out"
''
