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
  execPreText =
    if builtins.isList execPre then
      lib.concatStringsSep "\n" (map toString execPre)
    else
      toString execPre;
  # Config generation lives in the freeradius preStart script (store
  # files installed from there); the generated eap/radiusd/site texts
  # are defined in the module source, so assert those there and the
  # operational wiring in the script.
  scriptText = guest.systemd.services.freeradius.preStart or "";
  moduleText = builtins.readFile ../modules/nixos/radius-ldap.nix;
  loadCreds = lib.concatStringsSep "\n" (map toString (service.LoadCredential or [ ]));
  # The clients template and its secrets are rendered on the HOST and
  # shared/staged into the guest (guests never decrypt sops themselves).
  clients = host.sops.templates."radius/clients.conf".content or "";
  stagingText = guest.systemd.services.radius-secrets-setup.script or "";
  sharesText = builtins.toJSON (guest.microvm.shares or [ ]);
  ap = "aruba-ap515";
  radiusEnabled =
    guest.lucy.services.radius.enable or (guest.lucy.services.radiusLdap.enable or false);
  checkAll =
    # The Aruba AP is the only RADIUS client; its secret comes from SOPS.
    lib.hasInfix "ipaddr = 10.8.0.141" clients
    && lib.hasInfix "client ${ap}" clients
    && lib.hasInfix "radius/ap515-secret" (
      toString (host.sops.secrets."radius/ap515-secret".key or "")
    )
    && builtins.elem 1812 guest.networking.firewall.allowedUDPPorts
    && builtins.elem 1813 guest.networking.firewall.allowedUDPPorts
    && guest.services.freeradius.enable
    && radiusEnabled
    # EAP-TTLS/PAP against the local users file; no LDAP bind-as-user.
    && lib.hasInfix "default_eap_type = ttls" moduleText
    && lib.hasInfix "Auth-Type := PAP" moduleText
    && lib.hasInfix "/run/radius/users" moduleText
    && lib.hasInfix "nix2twink.gay" moduleText
    && !lib.hasInfix "radius.nix2twink.gay" moduleText
    && !lib.hasInfix "Auth-Type LDAP" (moduleText + scriptText)
    # Operational wiring in the preStart script.
    && lib.hasInfix "Cleartext-Password" scriptText
    && lib.hasInfix "checkhost nix2twink.gay" scriptText
    && lib.hasInfix "clients.conf" scriptText
    && lib.hasInfix "mods/always" scriptText
    # Host-rendered secrets staged into the guest tmpfs.
    && lib.hasInfix "/run/radius-secrets/clients.conf" stagingText
    && lib.hasInfix "/run/radius-secrets/lucy-password" loadCreds
    && lib.hasInfix "/run/secrets/rendered/radius" sharesText
    && lib.hasInfix "/run/secrets/sso/users" sharesText
    && lib.hasInfix "radiusd" scriptText
    && lib.hasInfix "-C -d" scriptText
    && scriptText != ""
    && !lib.hasInfix "ldap" (lib.toLower scriptText)
    && !lib.hasInfix "ldap" (lib.toLower loadCreds)
    # Fast reconnect via persisted TLS session cache + hardened ciphers.
    && lib.hasInfix "tlscache" scriptText
    && lib.hasInfix "lifetime = 8" moduleText
    && lib.hasInfix "ECDHE+AESGCM" moduleText
    # The unit must stay loadable: ExecStartPre is a single-line script
    # reference, never a multi-line inline bash -c value.
    && (if builtins.isString execPre then !lib.hasInfix "\n" execPreText else true);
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
  scriptText=${pkgs.writeText "radius-freeradius-prestart.txt" scriptText}
  moduleText=${pkgs.writeText "radius-ldap-module.txt" moduleText}
  grep -q "default_eap_type = ttls" "$moduleText"
  grep -q "Auth-Type := PAP" "$moduleText"
  grep -q "/run/radius/users" "$moduleText"
  grep -q "Cleartext-Password" "$scriptText"
  grep -q "checkhost nix2twink.gay" "$scriptText"
  grep -q "clients.conf" "$scriptText"
  grep -q "mods/always" "$scriptText"
  stagingText=${pkgs.writeText "radius-staging.txt" stagingText}
  grep -q "/run/radius-secrets/clients.conf" "$stagingText"
  grep -q "/run/secrets/sso/users/lucy" "$stagingText"
  grep -q -- "-C -d" "$scriptText"
  grep -q "tlscache" "$scriptText"
  grep -q "lifetime = 8" "$moduleText"
  grep -q "ECDHE+AESGCM" "$moduleText"
  if grep -qi "ldap" "$scriptText"; then
    echo "FAIL: ldap reference in freeradius generated config" >&2
    exit 1
  fi
  echo "  OK: TTLS/PAP with local users file, no LDAP, AP client + cert sync wired"
  touch "$out"
''
