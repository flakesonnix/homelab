{
  lib,
  toggles,
  ...
}:
# Lokal (qemu:///system, p53 libvirtd) + remote mireo
# (qemu+ssh://root@10.8.0.1/system). Beide vorseeden + autoconnect,
# damit die GUI direkt verbunden öffnet.
# No packages: NixOS side provides virt-manager (modules/nixos/base.nix).
lib.optionalAttrs (toggles.virtManager.enable or false) {
  packages = [ ];
  files = { };
  sessionVariables = { };
  systemdUserServices = { };
  dconf = {
    "org/virt-manager/virt-manager/connections" = {
      uris = [
        "qemu:///system"
        "qemu+ssh://root@10.8.0.1/system"
      ];
      autoconnect = [
        "qemu:///system"
        "qemu+ssh://root@10.8.0.1/system"
      ];
    };
  };
}
