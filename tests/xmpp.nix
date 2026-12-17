{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  xmpp = host.systemd.services.prosody-xmpp;
  forward = host.systemd.services.prosody-xmpp-forward.serviceConfig.ExecStart;
in
assert host.services.jitsi-meet.prosody.lockdown;
assert host.services.prosody.enable;
assert xmpp.serviceConfig.User == "prosody";
assert builtins.elem pkgs.diffutils host.systemd.services.prosody-xmpp-certificates.path;
assert builtins.elem "ldap-bind-password:/run/secrets/lldap/admin-password"
  xmpp.serviceConfig.LoadCredential;
assert lib.hasInfix ":5222:127.0.0.1:5223" forward;
assert lib.hasInfix ":5269:127.0.0.1:5269" forward;
assert !(builtins.elem 5222 host.networking.firewall.allowedTCPPorts);
assert !(builtins.elem 5269 host.networking.firewall.allowedTCPPorts);
pkgs.runCommand "xmpp-test"
  {
    nativeBuildInputs = [
      pkgs.openssl
      pkgs.openldap
      pkgs.diffutils
      pkgs.python3
      (pkgs.prosody.override { withExtraLuaPackages = p: [ p.lualdap ]; })
    ];
  }
  ''
    LDAP_SLAPD=${pkgs.openldap}/libexec/slapd LDAP_SCHEMA=${pkgs.openldap}/etc/schema python3 ${./xmpp.py} ${
      host.environment.etc."prosody-xmpp.cfg.lua".source
    } ${pkgs.writeText "xmpp-certificates-script" host.systemd.services.prosody-xmpp-certificates.script}
    touch "$out"
  ''
