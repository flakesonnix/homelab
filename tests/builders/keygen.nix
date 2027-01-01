{
  pkgs,
  lib,
  self,
  dotfilesLib,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib dotfilesLib; }) dotfilesLib nixosEval forceB;
  mkKeyGenService = dotfilesLib.secretKeys.mkKeyGenService;

  keygenCfg = nixosEval [
    (mkKeyGenService {
      serviceName = "grafana";
      secretFile = "/var/lib/grafana/secret.key";
      user = "grafana";
      group = "grafana";
      bytes = 48;
      format = "base64";
      extraCommands = "chown grafana:grafana /var/lib/grafana/secret.key";
    })
  ];
  keygenScript = keygenCfg.systemd.services."grafana-secret-key".script;
  checkKeygen =
    forceB (
      keygenCfg.systemd.services."grafana-secret-key".before == [ "grafana.service" ]
    ) "mkKeyGenService: before"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".requiredBy == [ "grafana.service" ]
    ) "mkKeyGenService: requiredBy"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".wantedBy == [ "multi-user.target" ]
    ) "mkKeyGenService: wantedBy"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.Type == "oneshot"
    ) "mkKeyGenService: Type"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.user == "grafana"
    ) "mkKeyGenService: user"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.group == "grafana"
    ) "mkKeyGenService: group"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.UMask == "0077"
    ) "mkKeyGenService: UMask"
    && forceB (lib.hasInfix "head -c 48 /dev/urandom | base64 > \"/var/lib/grafana/secret.key\"" keygenScript) "mkKeyGenService: base64 generation"
    && forceB (lib.hasInfix "chown grafana:grafana" keygenScript) "mkKeyGenService: extraCommands"
    && forceB (
      keygenCfg.systemd.services.grafana.after == [ "grafana-secret-key.service" ]
    ) "mkKeyGenService: target after"
    && forceB (
      keygenCfg.systemd.services.grafana.requires == [ "grafana-secret-key.service" ]
    ) "mkKeyGenService: target requires";

  keygenRawScript =
    (nixosEval [
      (mkKeyGenService {
        serviceName = "fixture-app";
        secretFile = "/var/lib/fixture-app/client_session_key.aes";
        user = "fixture-app";
        group = "fixture-app";
        bytes = 96;
      })
    ]).systemd.services."fixture-app-secret-key".script;
  checkKeygenRaw =
    forceB (lib.hasInfix "head -c 96 /dev/urandom > \"/var/lib/fixture-app/client_session_key.aes\"" keygenRawScript) "mkKeyGenService: raw generation"
    && forceB (!lib.hasInfix "base64" keygenRawScript) "mkKeyGenService: raw must not base64-encode";
in
{
  inherit
    mkKeyGenService
    keygenCfg
    keygenScript
    checkKeygen
    keygenRawScript
    checkKeygenRaw
    ;
}
