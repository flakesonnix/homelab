{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.gaming;
in
{
  # mt76x2u claims the Xbox wireless dongle (045e:02fe, MT7612 inside),
  # loads Wi-Fi firmware into it and the dongle reset-loops. xone loads
  # the dongle firmware (pkgs.xone-dongle-firmware) instead.
  config = lib.mkIf (cfg.enable && cfg.xone.enable) {
    boot.extraModulePackages = [ config.boot.kernelPackages.xone ];
    boot.blacklistedKernelModules = [
      "mt76x2u"
      "xpad"
    ];
    hardware.firmware = [ pkgs.xone-dongle-firmware ];
  };
}
