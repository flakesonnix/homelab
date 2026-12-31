{
  pkgs,
  lib,
  self,
}:
let
  inherit (pkgs) lib;
  defaultCfg = import ../data/hosts/ff-bb/settings.nix { inherit lib; };
  # Fixture with the facts the real device still has to provide
  # (model/profile + wizard allocation). Documentation-range IPs
  # only — this is never flashed.
  fixtureCfg = lib.recursiveUpdate defaultCfg {
    target = "bmips/bcm6328";
    profile = "inteno_xg6846";
    radios."2g".meshIp = "10.10.0.1";
    radios."5g".meshIp = "10.10.0.2";
    clientNetwork = "10.104.0.0/27";
    bandwidthUpMbps = 10;
    bandwidthDownMbps = 50;
    latitude = 52.52;
    longitude = 13.405;
  };
  mkOverlay =
    nodeConfig:
    import ../pkgs/ff-bb-firmware/default.nix {
      inherit pkgs lib;
      inherit nodeConfig;
    };
  fixture = mkOverlay fixtureCfg;
  applyText = builtins.readFile fixture.passthru.applyScript;
  defaultOverlay = mkOverlay null;
in
assert defaultCfg.hostname == "ff-bb";
assert defaultCfg.variant == "tunneldigger";
assert defaultCfg.falterVersion == "1.6.0" && defaultCfg.openwrtRelease == "25.12.7";
assert fixture.passthru.cfg.target == "bmips/bcm6328";
assert fixture.passthru.cfg.profile == "inteno_xg6846";
# Generated UCI apply script: system/freifunk identity + contact.
assert lib.hasInfix "system.@system[0].hostname=ff-bb" applyText;
assert lib.hasInfix "freifunk.community.name=berlin" applyText;
assert lib.hasInfix "system.@system[0].latitude=52.52" applyText;
# Mesh radios: configured bands rendered, wizard disabled.
assert lib.hasInfix "meship='10.10.0.1'" applyText;
assert lib.hasInfix "meship='10.10.0.2'" applyText;
assert lib.hasInfix "ffwizard.settings.runbefore=true" applyText;
assert lib.hasInfix "ffwizard.settings.sharenet=1" applyText;
# Client network math for a /27: router .1, limit 2^5-3 = 29.
assert lib.hasInfix "network.dhcp.ipaddr=10.104.0.1" applyText;
assert lib.hasInfix "network.dhcp.netmask=255.255.255.224" applyText;
assert lib.hasInfix "dhcp.dhcp.limit=29" applyText;
assert lib.hasInfix "olsrd.$hna.netaddr=10.104.0.0" applyText;
# Uplink sharing: QoS in kbit/s + SmartGateway speed.
assert lib.hasInfix "qos.ffuplink.upload=10000" applyText;
assert lib.hasInfix "qos.ffuplink.download=50000" applyText;
assert lib.hasInfix "network.ffuplink.disabled=0" applyText;
# Bootstrap overlay (no allocation yet) must not invent mesh IPs
# and must leave the wizard in charge (no runbefore marker).
assert !(lib.hasInfix "meship='" (builtins.readFile defaultOverlay.passthru.applyScript));
assert !(lib.hasInfix "runbefore=true" (builtins.readFile defaultOverlay.passthru.applyScript));
pkgs.runCommand "ff-bb-firmware-check"
  {
    nativeBuildInputs = [
      pkgs.busybox
      pkgs.shellcheck
    ];
  }
  ''
    set -euo pipefail
    echo "=== ff-bb-firmware ==="
    test -x ${fixture}/etc/uci-defaults/zz99-ff-bb
    test -x ${fixture}/usr/lib/ff-bb/apply.sh
    test -x ${fixture}/etc/init.d/ff-bb
    cmp ${fixture}/etc/uci-defaults/zz99-ff-bb ${fixture}/usr/lib/ff-bb/apply.sh
    busybox sh -n ${fixture}/usr/lib/ff-bb/apply.sh
    busybox sh -n ${fixture}/etc/init.d/ff-bb
    shellcheck -s sh ${fixture}/usr/lib/ff-bb/apply.sh
    grep -q '^/usr/lib/ff-bb/apply.sh$' ${fixture}/etc/sysupgrade.conf
    grep -q '^/etc/init.d/ff-bb$' ${fixture}/etc/sysupgrade.conf
    grep -q '^/etc/dropbear/authorized_keys$' ${fixture}/etc/sysupgrade.conf
    test -s ${fixture}/etc/dropbear/authorized_keys
    ! grep -q 'IFTESTPUBLICKKEY' ${fixture}/etc/dropbear/authorized_keys
    grep -q 'START=99' ${fixture}/etc/init.d/ff-bb
    echo "  OK: overlay layout, shell syntax, sysupgrade preservation"
    touch "$out"
  ''
