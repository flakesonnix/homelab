{
  pkgs,
  lib,
  self,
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
  moduleText = builtins.readFile ../modules/nixos/ap515.nix;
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
    # Generated Instant CLI fragments (from options, in Nix).
    && lib.hasInfix "wlan auth-server" moduleText
    && lib.hasInfix "acctport" moduleText
    && lib.hasInfix "opmode" moduleText
    && lib.hasInfix "g-channels" moduleText
    && lib.hasInfix "a-channels" moduleText
    && lib.hasInfix "band-steering" moduleText
    && lib.hasInfix "wide-bands" moduleText
    # Secrets are placeholders in the store file, substituted at apply
    # time from credentials -- never literal values in Nix.
    && lib.hasInfix "__AP515_RADIUS_SECRET__" moduleText
    && lib.hasInfix "__AP515_PSK_" moduleText
    && !lib.hasInfix "ENC[" moduleText
    # Apply wiring: swarm.cgi login + config push, credentials, timer.
    && lib.hasInfix "opcode=login" scriptText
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
pkgs.runCommand "ap515-check" { inherit checkAll; } ''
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
  echo "  OK: typed options render Instant CLI, secrets stay placeholders, apply service + timer wired"
  touch "$out"
''
