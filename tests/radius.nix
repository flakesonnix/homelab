{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.radius.config.config;
  service = guest.systemd.services.freeradius.serviceConfig;
  execPre = service.ExecStartPre or "";
  configText =
    if builtins.isList execPre then
      lib.concatStringsSep "\n" (map toString execPre)
    else
      toString execPre;
  loadCreds = lib.concatStringsSep "\n" (map toString (service.LoadCredential or [ ]));
  clients = guest.sops.templates."radius/clients.conf".content or "";
  ap = "aruba-ap515";
  radiusEnabled =
    guest.lucy.services.radius.enable or (guest.lucy.services.radiusLdap.enable or false);
  checkAll =
    # The Aruba AP is the only RADIUS client; its secret comes from SOPS.
    lib.hasInfix "ipaddr = 10.8.0.141" clients
    && lib.hasInfix "client ${ap}" clients
    && lib.hasInfix "radius/ap515-secret" (
      toString (guest.sops.secrets."radius/ap515-secret".key or "")
    )
    && builtins.elem 1812 guest.networking.firewall.allowedUDPPorts
    && builtins.elem 1813 guest.networking.firewall.allowedUDPPorts
    && guest.services.freeradius.enable
    && radiusEnabled
    # EAP-TTLS/PAP against the local users file; no LDAP bind-as-user.
    && lib.hasInfix "default_eap_type = ttls" configText
    && lib.hasInfix "Auth-Type := PAP" configText
    && lib.hasInfix "/run/radius/users" configText
    && lib.hasInfix "Cleartext-Password" configText
    && !lib.hasInfix "Auth-Type LDAP" configText
    && !lib.hasInfix "ldap" (lib.toLower configText)
    && !lib.hasInfix "ldap" (lib.toLower loadCreds)
    && lib.hasInfix "nix2twink.gay" configText
    && !lib.hasInfix "radius.nix2twink.gay" configText
    && lib.hasInfix "checkhost nix2twink.gay" configText;
in
# Public Let's Encrypt certificate, synced from gelbetasse for both services.
assert lib.hasInfix "gelbetasse.org" (toString guest.systemd.services.radius-certificates.script);
assert guest.systemd.timers.radius-certificates.wantedBy == [ "timers.target" ];
assert lib.hasInfix "radius-certificates.service" (
  toString guest.systemd.services.freeradius.wants
);
assert checkAll;
pkgs.runCommand "radius-check" { inherit checkAll; } ''
  set -euo pipefail
  echo "=== RADIUS (FreeRADIUS, EAP-TTLS/PAP, local users) ==="
  configText=${pkgs.writeText "radius-freeradius-execstartpre.txt" configText}
  grep -q "default_eap_type = ttls" "$configText"
  grep -q "Auth-Type := PAP" "$configText"
  grep -q "/run/radius/users" "$configText"
  grep -q "Cleartext-Password" "$configText"
  if grep -qi "ldap" "$configText"; then
    echo "FAIL: ldap reference in freeradius generated config" >&2
    exit 1
  fi
  echo "  OK: TTLS/PAP with local users file, no LDAP, AP client + cert sync wired"
  touch "$out"
''
