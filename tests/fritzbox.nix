{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  cfg = host.lucy.services.fritzbox;
  service = host.systemd.services.fritzbox-apply;
  scriptText = service.script or "";
  loadCreds = lib.concatStringsSep "\n" (map toString (service.serviceConfig.LoadCredential or [ ]));
  timer = host.systemd.timers.fritzbox-apply.timerConfig or { };
  moduleText = builtins.readFile ../modules/nixos/fritzbox.nix;

  # Minimal synthetic export: top-level ipv6{} stanza (the patch
  # target) plus a multiwan/ipv6_lte lookalike block that must NOT be
  # touched (mirrors the real 6660 export from 2026-12-25).
  fixture = pkgs.writeText "fritzbox-fixture.export" ''
    **** FRITZ!Box 6660 Cable CONFIGURATION EXPORT
    Password=$$$$FIXTURE
    FirmwareVersion=252.08.02
    **** CFGFILE:ar7.cfg
    ipv6 {
            version = 1;
            dhcpv6lanmode = dhcpv6lanmode_onlyprefixes;
            dpcpv6_default_pdlen = 62;
            dhcpv6_preference = 0;
            dhcpv6c_use_wanted_prefixlen = no;
            dhcpv6c_wanted_prefixlen = 62;
            dhcpv6c_use_rapid_commit = yes;
    }
    multiwan {
            ipv6_lte {
                    dhcpv6c_use_wanted_prefixlen = no;
                    dhcpv6c_wanted_prefixlen = 62;
            }
    }
    **** END OF FILE ****
    **** END OF EXPORT 00000000 ****
  '';

  checkAll =
    cfg.enable
    && cfg.ipAddress == "192.168.178.1"
    && cfg.username == "fritz2272"
    && cfg.ipv6.prefixLength == 56
    && cfg.serveAddress == "192.168.178.25"
    && cfg.servePort == 18080
    # TR-064 DeviceConfig fetch/patch/import wiring in the module.
    && lib.hasInfix "X_AVM-DE_GetConfigFile" moduleText
    && lib.hasInfix "X_AVM-DE_SetConfigFile" moduleText
    && lib.hasInfix "dpcpv6_default_pdlen" moduleText
    && lib.hasInfix "dhcpv6c_use_wanted_prefixlen" moduleText
    && lib.hasInfix "END OF EXPORT" moduleText
    && lib.hasInfix "fritzbox-checksum-fixer" moduleText
    && !lib.hasInfix "ENC[" moduleText
    # Apply wiring: digest-auth SOAP, checksum verify before patch,
    # one-shot HTTP serve for the import fetch, credentials, timer.
    && lib.hasInfix "upnp/control/deviceconfig" scriptText
    && lib.hasInfix "--digest" scriptText
    && lib.hasInfix "GetConfigFile" scriptText
    && lib.hasInfix "SetConfigFile" scriptText
    && lib.hasInfix "-fritzbox-export-fix.pl verify" scriptText
    && lib.hasInfix "-fritzbox-export-fix.pl patch" scriptText
    && lib.hasInfix "http.server" scriptText
    && lib.hasInfix "FRITZBOX_DRY_RUN" scriptText
    && lib.hasInfix "password:/run/secrets/fritzbox/password" loadCreds
    && lib.hasInfix "export-password:/run/secrets/fritzbox/export-password" loadCreds
    && builtins.hasAttr "fritzbox/password" host.sops.secrets
    && builtins.hasAttr "fritzbox/export-password" host.sops.secrets
    && (timer.OnUnitActiveSec or "") == cfg.applyInterval
    # OnActiveSec, not OnBootSec (see modules/nixos/fritzbox.nix).
    && (timer.OnActiveSec or "") == "2min"
    && !(timer ? OnBootSec)
    && (timer.Unit or "") == "fritzbox-apply.service"
    # Import file port open on both WAN interface names only.
    && lib.elem cfg.servePort (host.networking.firewall.interfaces."enp3s0".allowedTCPPorts or [ ])
    && lib.elem cfg.servePort (host.networking.firewall.interfaces."enp4s0".allowedTCPPorts or [ ])
    # ldap-guard front door for the box UI (mireo Caddy vhost): DNS via
    # dnsmasq AND the AdGuard primary resolver, forward_auth gate,
    # proxy to the box with the Host header it requires (foreign
    # Host -> 400, verified live), and the nft drops that make the
    # guard the only path from the homelab LAN.
    && lib.elem "fritz.intrnl.home.arpa,fritz.home.arpa,fritz,10.8.0.1,fd00:cafe:1::1" host.services.dnsmasq.settings.host-record
    && lib.elem "fritz.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."10.8.0.1"
    && lib.elem "fritz.home.arpa" host.microvm.vms.dns.config.config.networking.hosts."fd00:cafe:1::1"
    &&
      lib.hasInfix "forward_auth 127.0.0.1:9099"
        host.services.caddy.virtualHosts."https://fritz.home.arpa".extraConfig
    &&
      lib.hasInfix "reverse_proxy 192.168.178.1"
        host.services.caddy.virtualHosts."https://fritz.home.arpa".extraConfig
    &&
      lib.hasInfix "header_up Host 192.168.178.1"
        host.services.caddy.virtualHosts."https://fritz.home.arpa".extraConfig
    && lib.hasInfix "192.168.178.1 tcp dport" host.networking.nftables.tables.fritz-ui-deny.content
    && lib.hasInfix "drop" host.networking.nftables.tables.fritz-ui-deny.content
    && lib.hasInfix "fd0b:f7ef:4ed5::/64 tcp dport" host.networking.nftables.tables.fritz-ui-deny6.content
    && lib.hasInfix "drop" host.networking.nftables.tables.fritz-ui-deny6.content;
in
assert checkAll;
pkgs.runCommand "fritzbox-check"
  {
    nativeBuildInputs = [ pkgs.perl ];
    inherit checkAll;
    # Realises the unit (and with it the embedded perl fixer store
    # path referenced by the apply script).
    fritzboxUnit = host.systemd.units."fritzbox-apply.service".unit;
  }
  ''
    set -euo pipefail
    echo "=== FRITZ!Box (declarative TR-064 config management) ==="
    moduleText=${pkgs.writeText "fritzbox-module.txt" moduleText}
    scriptText=${pkgs.writeText "fritzbox-apply-script.txt" scriptText}
    for pat in "X_AVM-DE_GetConfigFile" "X_AVM-DE_SetConfigFile" \
               "dpcpv6_default_pdlen" "dhcpv6c_use_wanted_prefixlen" \
               "END OF EXPORT" "fritzbox-checksum-fixer"; do
      grep -q -- "$pat" "$moduleText"
    done
    for pat in "upnp/control/deviceconfig" "--digest" "GetConfigFile" \
               "SetConfigFile" "http.server" "FRITZBOX_DRY_RUN"; do
      grep -q -- "$pat" "$scriptText"
    done

    # Run the module's own embedded perl fixer on the synthetic
    # export: patching must touch only the top-level ipv6{} stanza,
    # leave the ipv6_lte lookalike at 62/no, and produce a file whose
    # recomputed checksum verifies.
    fixer=$(grep -o '/nix/store/[^ ]*-fritzbox-export-fix\.pl' "$scriptText" | head -n 1)
    [ -n "$fixer" ] || { echo "FAIL: embedded perl fixer not found in apply script" >&2; exit 1; }
    echo "--- fixer: $fixer ---"
    cp ${fixture} ./patched.export
    chmod +w ./patched.export
    perl "$fixer" show ./patched.export
    perl "$fixer" patch ./patched.export 56
    perl "$fixer" verify ./patched.export
    perl "$fixer" show ./patched.export | grep -qx 'default_pdlen=56 use_wanted=yes wanted=56' \
      || { echo "FAIL: top-level ipv6 stanza not patched to 56/yes/56" >&2; exit 1; }
    grep -q 'dpcpv6_default_pdlen = 56;' ./patched.export
    # ipv6_lte lookalike untouched: exactly one remaining "no" line.
    [ "$(grep -c 'dhcpv6c_use_wanted_prefixlen = no;' ./patched.export)" = "1" ] \
      || { echo "FAIL: ipv6_lte block was patched too" >&2; exit 1; }
    [ "$(grep -c 'dhcpv6c_use_wanted_prefixlen = yes;' ./patched.export)" = "1" ] \
      || { echo "FAIL: expected exactly one patched yes line" >&2; exit 1; }
    # Stale stored checksum must fail verification (guards the
    # refuse-to-patch path in the apply script).
    cp ${fixture} ./stale.export
    if perl "$fixer" verify ./stale.export >/dev/null 2>&1; then
      echo "FAIL: fixture with dummy checksum verified" >&2; exit 1
    fi
    echo "  OK: declared /56 stanza patches top-level ipv6 only, checksum verifies, stale CRC rejected"
    touch "$out"
  ''
