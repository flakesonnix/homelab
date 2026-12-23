{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  xmpp = host.systemd.services.prosody-xmpp;
  forward = host.systemd.services.prosody-xmpp-forward.serviceConfig.ExecStart;
  configText = builtins.readFile host.environment.etc."prosody-xmpp.cfg.lua".source;
  provision = host.systemd.services.prosody-provision;
  xmppCreds = lib.concatStringsSep "\n" (map toString (xmpp.serviceConfig.LoadCredential or [ ]));
in
assert host.services.jitsi-meet.prosody.lockdown;
assert host.services.prosody.enable;
assert xmpp.serviceConfig.User == "prosody";
assert builtins.elem pkgs.diffutils host.systemd.services.prosody-xmpp-certificates.path;
# Internal hashed accounts only: no LDAP bind credential or config.
assert lib.hasInfix ''authentication = "internal_hashed"'' configText;
assert !lib.hasInfix "ldap" (lib.toLower configText);
assert !lib.hasInfix "ldap" (lib.toLower xmppCreds);
assert lib.hasInfix ''admins = { "lucy@nix2twink.gay" }'' configText;
# Local accounts are provisioned from sops password files at boot.
assert builtins.elem "lucy-password:/run/secrets/sso/users/lucy" (
  provision.serviceConfig.LoadCredential or [ ]
);
assert builtins.elem "test-password:/run/secrets/sso/users/test" (
  provision.serviceConfig.LoadCredential or [ ]
);
assert lib.hasInfix "prosodyctl register" provision.script;
assert builtins.elem "prosody-provision.service" xmpp.after;
assert builtins.elem "prosody-provision.service" xmpp.wants;
assert lib.hasInfix ":5222:127.0.0.1:5223" forward;
assert lib.hasInfix ":5269:127.0.0.1:5269" forward;
assert !(builtins.elem 5222 host.networking.firewall.allowedTCPPorts);
assert !(builtins.elem 5269 host.networking.firewall.allowedTCPPorts);
pkgs.runCommand "xmpp-test"
  {
    nativeBuildInputs = [
      pkgs.openssl
      pkgs.diffutils
      pkgs.python3
      pkgs.prosody
    ];
  }
  ''
    python3 ${./xmpp.py} ${
      host.environment.etc."prosody-xmpp.cfg.lua".source
    } ${pkgs.writeText "xmpp-certificates-script" host.systemd.services.prosody-xmpp-certificates.script} ${pkgs.writeText "prosody-provision-script" provision.script}
    touch "$out"
  ''
