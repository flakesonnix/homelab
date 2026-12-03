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
assert lib.hasInfix ":5222:127.0.0.1:5223" forward;
assert lib.hasInfix ":5269:127.0.0.1:5269" forward;
assert !(builtins.elem 5222 host.networking.firewall.allowedTCPPorts);
assert !(builtins.elem 5269 host.networking.firewall.allowedTCPPorts);
pkgs.runCommand "xmpp-test"
  {
    nativeBuildInputs = [
      pkgs.openssl
      pkgs.python3
      pkgs.prosody
    ];
  }
  ''
    python3 ${./xmpp.py} ${host.environment.etc."prosody-xmpp.cfg.lua".source}
    touch "$out"
  ''
