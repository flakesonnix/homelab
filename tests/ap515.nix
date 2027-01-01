{
  pkgs,
  lib,
  self,
  nixhearth,
}:
let
  host = self.nixosConfigurations.mireo.config;
  cfg = host.lucy.services.ap515;
  service = host.systemd.services.ap515-apply;
  scriptText = service.script or "";
  loadCreds = lib.concatStringsSep "\n" (map toString (service.serviceConfig.LoadCredential or [ ]));
  timer = host.systemd.timers.ap515-apply.timerConfig or { };
  # The generated Instant CLI is rendered from typed options in the
  # module source; assert the template fragments there and the
  # operational wiring in the derived service/script.
  moduleText = builtins.readFile (nixhearth.outPath + "/modules/nixos/ap515.nix");
  ssidsText = builtins.toJSON cfg.ssids;
  checkAll =
    cfg.enable
    && cfg.ipAddress == "10.8.0.141"
    && cfg.radiusServer.host == "10.8.0.37"
    && cfg.radiusServer.port == 1812
    && cfg.radiusServer.acctPort == 1813
    && lib.hasInfix "nix2twink" ssidsText
    && lib.hasInfix "AP-solut Vodka" ssidsText
    && lib.hasInfix "nix2twink-radius" ssidsText
    # Radio desired state: dense-environment tuning (scan
    # 2026-12-31) -- ARM free choice within 2.4 GHz 1/6/11 and
    # 5 GHz non-DFS sets, prefer-higher-band, fair-access airtime,
    # tx-power window capped at 9..18, ClientMatch on.
    &&
      cfg.radio.gChannels == [
        1
        6
        11
      ]
    &&
      cfg.radio.aChannels == [
        36
        40
        44
        48
        149
        153
        157
        161
        165
      ]
    && cfg.radio.bandSteering == "prefer-higher-band"
    && cfg.radio.airTimeFairness == "fair-access"
    && cfg.radio.minTxPower == 9
    && cfg.radio.maxTxPower == 18
    && cfg.radio.scanning
    && cfg.radio.clientMatch
    # Min TX rates: enterprise SSID floor 12, PSK transition SSID
    # floor 6 (drops only legacy 802.11b rates). SSID order mirrors
    # data/hosts/mireo/services.nix.
    && (lib.elemAt cfg.ssids 0).gMinTxRate == 12
    && (lib.elemAt cfg.ssids 0).aMinTxRate == 12
    && (lib.elemAt cfg.ssids 1).gMinTxRate == 6
    && (lib.elemAt cfg.ssids 1).aMinTxRate == 6
    # Freifunk extension SSID: open berlin.freifunk.net on VLAN 40
    # (wired extension of ff-bb -- InstantOS cannot join the Gluon
    # 802.11s mesh; see services.nix).
    && (lib.elemAt cfg.ssids 2).profile == "freifunk-berlin"
    && (lib.elemAt cfg.ssids 2).essid == "berlin.freifunk.net"
    && (lib.elemAt cfg.ssids 2).type == "open"
    && (lib.elemAt cfg.ssids 2).vlan == 40
    && !(lib.elemAt cfg.ssids 2).dot11k
    && !(lib.elemAt cfg.ssids 2).dot11v
    && !(lib.elemAt cfg.ssids 2).dot11r
    # Uplink trunk: native VLAN 1 homelab only. The Freifunk leg
    # leaves via the free second port (downlink access VLAN 40 to
    # ff-bb's LAN), not via the uplink.
    && cfg.wiredPort.enable
    && cfg.wiredPort.profile == "trunk-homelab-freifunk"
    && cfg.wiredPort.port == 0
    && cfg.wiredPort.nativeVlan == 1
    && cfg.wiredPort.allowedVlans == [ 1 ]
    && cfg.wiredPort.downlink.enable
    && cfg.wiredPort.downlink.profile == "freifunk-lan"
    && cfg.wiredPort.downlink.port == 1
    && cfg.wiredPort.downlink.vlan == 40
    && lib.hasInfix "opensystem" moduleText
    && lib.hasInfix "wired-port-profile" moduleText
    && lib.hasInfix "switchport-mode trunk" moduleText
    && lib.hasInfix "-port-profile" moduleText
    # Generated Instant CLI fragments (from options, in Nix).
    && lib.hasInfix "wlan auth-server" moduleText
    && lib.hasInfix "acctport" moduleText
    && lib.hasInfix "no radsec" moduleText
    && lib.hasInfix "opmode" moduleText
    && lib.hasInfix "g-channels" moduleText
    && lib.hasInfix "a-channels" moduleText
    && lib.hasInfix "band-steering" moduleText
    && lib.hasInfix "wide-bands" moduleText
    && lib.hasInfix "    arm\n" moduleText
    && lib.hasInfix "no mdid" moduleText
    && lib.hasInfix "\"__AP515_PSK_" moduleText
    # Secrets are placeholders in the store file, substituted at apply
    # time from credentials -- never literal values in Nix.
    && lib.hasInfix "__AP515_RADIUS_SECRET__" moduleText
    && lib.hasInfix "__AP515_PSK_" moduleText
    && !lib.hasInfix "ENC[" moduleText
    # Apply wiring: swarm.cgi login + config push, credentials, timer.
    && lib.hasInfix "opcode=login" scriptText
    # Firmware 8.13 returns the session id as <data name="sid">,
    # not <sid> — the parser must handle the <data> form.
    && lib.hasInfix "<data name=\"sid\"" scriptText
    && lib.hasInfix "opcode=config" scriptText
    && lib.hasInfix "swarm.cgi" scriptText
    && lib.hasInfix "AP515_DRY_RUN" scriptText
    && lib.hasInfix "admin-password:/run/secrets/radius/ap515-admin-pw" loadCreds
    && lib.hasInfix "radius-secret:/run/secrets/radius/ap515-secret" loadCreds
    && builtins.hasAttr "radius/ap515-admin-pw" host.sops.secrets
    && builtins.hasAttr "radius/ap515-secret" host.sops.secrets
    && (timer.OnUnitActiveSec or "") == cfg.applyInterval
    # OnActiveSec, not OnBootSec: activation restarts the timer and
    # OnBootSec (long past) would fire the apply instantly during
    # switch-to-configuration, failing the whole switch (exit 4).
    && (timer.OnActiveSec or "") == "2min"
    && !(timer ? OnBootSec)
    && (timer.Unit or "") == "ap515-apply.service";
in
assert checkAll;
pkgs.runCommand "ap515-check"
  {
    inherit checkAll;
    # Realises the unit (and with it the generated ap515.instant CLI
    # referenced by the apply script) in the sandbox store.
    ap515Unit = host.systemd.units."ap515-apply.service".unit;
  }
  ''
    set -euo pipefail
    echo "=== AP515 (declarative Aruba Instant management) ==="
    moduleText=${pkgs.writeText "ap515-module.txt" moduleText}
    scriptText=${pkgs.writeText "ap515-apply-script.txt" scriptText}
    for pat in "wlan auth-server" "acctport" "opmode" "g-channels" "a-channels" \
               "band-steering" "wide-bands" "__AP515_RADIUS_SECRET__" "__AP515_PSK_"; do
      grep -q -- "$pat" "$moduleText"
    done
    for pat in "opcode=login" "opcode=config" "swarm.cgi" "AP515_DRY_RUN"; do
      grep -q -- "$pat" "$scriptText"
    done
    # The actually generated CLI (from the mireo cfg): desired state
    # after the dense-environment tuning of 2026-12-31.
    gen=$(grep -o '/nix/store/[^ ]*-ap515\.instant' "$scriptText" | head -n 1)
    echo "--- generated ap515.instant: $gen ---"; cat "$gen"
    for pat in "wlan auth-server nix2twink-radius" "no radsec" \
               "key __AP515_RADIUS_SECRET__" \
               "wlan ssid-profile nix2twink" 'wlan ssid-profile "AP-solut Vodka"' \
               "wlan ssid-profile freifunk-berlin" "essid berlin.freifunk.net" \
               "opmode opensystem" "vlan 40" "no dot11k" "no dot11v" \
               "wired-port-profile trunk-homelab-freifunk" \
               "switchport-mode trunk" "native-vlan 1" "allowed-vlan 1" \
               "enet0-port-profile trunk-homelab-freifunk" \
               "wired-port-profile freifunk-lan" \
               "switchport-mode access" "native-vlan 40" "allowed-vlan all" \
               "enet1-port-profile freifunk-lan" \
               "auth-server nix2twink-radius" "no mdid" \
               "g-channels 1,6,11" \
               "a-channels 36,40,44,48,149,153,157,161,165" \
               "g-min-tx-rate 12" "a-min-tx-rate 12" \
               "g-min-tx-rate 6" "a-min-tx-rate 6" \
               "no high-throughput-disable" \
               "no very-high-throughput-disable" \
               "high-efficiency-enable" \
               "band-steering prefer-higher-band" \
               "air-time-fairness fair-access" \
               "min-tx-power 9" "max-tx-power 18" \
               "wide-bands 5ghz" "no 160mhz-support" \
               "client-aware" "scanning" "client-match"; do
      grep -q -- "$pat" "$gen" || { echo "FAIL: missing in generated CLI: $pat" >&2; exit 1; }
    done
    grep -q '^arm$' "$gen"
    grep -q '^80mhz-support$' "$gen"
    # Channel whitelists replace the free-choice defaults; PSK SSID
    # untouched (passphraseSopsKey null).
    ! grep -q '^no g-channels' "$gen"
    ! grep -q '^no a-channels' "$gen"
    ! grep -q 'wpa-passphrase' "$gen"
    # Exactly one SSID carries a static VLAN (the Freifunk one);
    # homelab SSIDs stay untagged on the native VLAN.
    test "$(grep -c '^vlan 40$' "$gen")" = "1"
    # Wired trunk profile must be closed before the enet assignment
    # (first wired-port-profile block only; the downlink profile
    # follows enet0 and must not overwrite the captured lines).
    awk '/^wired-port-profile /{if(!w)w=NR} /^exit$/{if(w && !e)e=NR} /^enet0-port-profile /{if(!p)p=NR} END{exit !(w && e>w && p>e)}' "$gen" \
      || { echo "FAIL: enet0-port-profile assignment not after wired-port-profile block" >&2; exit 1; }
    # Radio commands must sit inside the `arm ... exit` block.
    awk '/^arm$/{a=NR} /^g-channels /{g=NR} /^band-steering /{b=NR} /^exit$/{if(a && !e)e=NR} END{exit !(a && g>a && b>a && e>b)}' "$gen" \
      || { echo "FAIL: radio commands not inside arm block" >&2; exit 1; }
    echo "  OK: typed options render Instant CLI, secrets stay placeholders, apply service + timer wired"
    touch "$out"
  ''
