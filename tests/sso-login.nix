{
  pkgs,
  lib,
  self,
}:
let
  # Eval-style gateway test: oauth2-proxy needs a real Pocket ID issuer, so
  # the consumer path is covered by the dokuwiki stub test instead. This
  # pins the generated gateway wiring (Caddy forward-auth + instances).
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;
  forceB = cond: msg: if cond then true else builtins.abort "SSO-LOGIN TEST ERROR: ${msg}";

  # sso.nix declares sops secrets/templates; stub the option surface so the
  # minimal eval does not need the real sops-nix module or secret files.
  sopsStub = { lib, ... }: {
    options.sops = {
      secrets = lib.mkOption {
        type = lib.types.attrs;
        default = { };
      };
      placeholder = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
      };
      templates = lib.mkOption {
        type = lib.types.attrs;
        default = { };
      };
      defaultSopsFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
      };
    };
    config.sops.placeholder."sso/oauth2-proxy-client-secret" =
      "/run/secrets/sso/oauth2-proxy-client-secret";
  };

  cfg = nixosEval [
    sopsStub
    ../modules/nixos/sso.nix
    {
      lucy.services.sso = {
        enable = true;
        protectedHosts = {
          "app.home.arpa" = {
            upstream = "http://127.0.0.1:8097";
            allowedGroups = [ "admins" ];
            publicPaths = [ "/status/*" ];
          };
          "other.home.arpa" = {
            upstream = "http://127.0.0.1:8097";
            allowedGroups = [ "users" ];
            loginBypassNetworks = [
              "127.0.0.1"
              "10.8.0.0/24"
            ];
          };
        };
      };
    }
  ];

  vhostText = name: cfg.services.caddy.virtualHosts."https://${name}".extraConfig;
  appText = vhostText "app.home.arpa";
  otherText = vhostText "other.home.arpa";
  allCaddyText = appText + "\n" + otherText;

  oauthUnitNames = lib.filter (n: lib.hasPrefix "oauth2-proxy" n) (
    builtins.attrNames cfg.systemd.services
  );
  oauthUnits = map (n: cfg.systemd.services.${n}) oauthUnitNames;
  unitText =
    unit:
    toString (unit.serviceConfig.ExecStart or "")
    + " "
    + lib.concatStringsSep " " (unit.serviceConfig.Environment or [ ])
    + " "
    + lib.concatStringsSep " " (unit.serviceConfig.LoadCredential or [ ]);
  allUnitText = lib.concatStringsSep "\n" (map unitText oauthUnits);
  etcText = lib.concatStringsSep "\n" (
    lib.filter builtins.isString (map (f: f.text or null) (lib.attrValues cfg.environment.etc))
  );
  allText = allCaddyText + "\n" + allUnitText + "\n" + etcText;

  # First host:port-looking token per unit (ExecStart --http-address or env).
  portOf =
    unit:
    let
      text = unitText unit;
      m = builtins.match ".*[:=](127[.]0[.]0[.]1:[0-9]+|localhost:[0-9]+|[0-9]{2,5}).*" text;
    in
    if m == null then null else builtins.elemAt m 0;
  ports = map portOf oauthUnits;

  checkAll =
    # Both vhosts are forward-auth gated on the Pocket ID oauth2-proxy.
    forceB (lib.hasInfix "forward_auth" appText) "app vhost: forward_auth present"
    && forceB (lib.hasInfix "forward_auth" otherText) "other vhost: forward_auth present"
    && forceB (lib.hasInfix "/sso/oauth2/auth" allCaddyText) "caddy: /sso/oauth2/auth subrequest"
    && forceB (lib.hasInfix "/sso/" allCaddyText) "caddy: /sso/ paths proxied to oauth2-proxy"
    && forceB (lib.hasInfix "copy_headers" allCaddyText) "caddy: copy_headers present"
    && forceB (lib.hasInfix "X-Auth-Request-User" allCaddyText) "caddy: X-Auth-Request-User copied"
    && forceB (lib.hasInfix "X-Auth-Request-Groups" allCaddyText) "caddy: X-Auth-Request-Groups copied"
    && forceB (lib.hasInfix "X-Auth-Request-Email" allCaddyText) "caddy: X-Auth-Request-Email copied"
    # Browser-supplied identity headers are stripped before the gateway.
    && forceB (lib.hasInfix "request_header -X-Auth-Request-User" allCaddyText) "caddy: browser X-Auth-Request-User stripped"
    && forceB (lib.hasInfix "request_header -Remote-User" allCaddyText) "caddy: browser Remote-User stripped"
    # Deliberate public GET paths and LAN guest bypass are rendered.
    && forceB (lib.hasInfix "/status/*" appText) "app vhost: publicPaths rendered"
    && forceB (lib.hasInfix "@public" appText) "app vhost: @public block rendered"
    && forceB (lib.hasInfix "remote_ip" otherText) "other vhost: loginBypassNetworks remote_ip matcher"
    && forceB (lib.hasInfix "10.8.0.0/24" otherText) "other vhost: login bypass network rendered"
    # One oauth2-proxy instance per distinct allowedGroups set (2 here),
    # on distinct ports.
    && forceB (
      builtins.length oauthUnitNames == 2
    ) "two groupsets -> two oauth2-proxy instances (got ${toString oauthUnitNames})"
    && forceB (
      builtins.length (lib.unique (map (u: toString (u.serviceConfig.ExecStart or "")) oauthUnits)) == 2
    ) "oauth2-proxy instances have distinct ExecStart"
    && forceB (lib.all (p: p != null) ports) "oauth2-proxy instances expose ports"
    && forceB (
      builtins.length (lib.unique ports) == builtins.length ports
    ) "oauth2-proxy instances use distinct ports (${toString ports})"
    # Group grants and the gateway client secret reach the instances.
    && forceB (lib.hasInfix "admins" allText) "admins group wired into gateway"
    && forceB (lib.hasInfix "users" allText) "users group wired into gateway"
    && forceB (lib.hasInfix "oauth2-proxy-client-secret" allText) "gateway client secret wired into instances"
    && forceB (lib.hasInfix "_oauth2_proxy" allText) "oauth2-proxy cookie domain configured"
    # The retired LDAP/Authelia stack is gone from the generated wiring.
    && forceB (!(cfg.systemd.services ? authelia-ldap)) "no authelia-ldap unit"
    && forceB (
      !(builtins.hasAttr "ldap" (cfg.services.authelia.instances or { }))
    ) "no authelia ldap instance"
    && forceB (!lib.hasInfix "authelia" (lib.toLower allText)) "no authelia strings in generated units"
    && forceB (!lib.hasInfix "ldap" (lib.toLower allText)) "no ldap strings in generated units";

  caddyTextFile = pkgs.writeText "sso-gateway-caddyfile.txt" allCaddyText;
  unitsTextFile = pkgs.writeText "sso-gateway-units.txt" allUnitText;
in
pkgs.runCommand "sso-login" { inherit checkAll; } ''
  set -euo pipefail
  echo "=== SSO gateway (oauth2-proxy / Pocket ID OIDC) ==="
  grep -q "forward_auth" ${caddyTextFile}
  grep -q "/sso/oauth2/auth" ${caddyTextFile}
  grep -q "copy_headers" ${caddyTextFile}
  grep -q "X-Auth-Request-User" ${caddyTextFile}
  grep -q "X-Auth-Request-Groups" ${caddyTextFile}
  grep -q "request_header -X-Auth-Request-User" ${caddyTextFile}
  grep -q "request_header -Remote-User" ${caddyTextFile}
  grep -q "@public" ${caddyTextFile}
  grep -q "remote_ip" ${caddyTextFile}
  grep -q "_oauth2_proxy" ${caddyTextFile}
  if grep -qi "authelia" ${caddyTextFile} ${unitsTextFile}; then
    echo "FAIL: authelia string in generated gateway wiring" >&2
    exit 1
  fi
  if grep -qi "ldap" ${caddyTextFile} ${unitsTextFile}; then
    echo "FAIL: ldap string in generated gateway wiring" >&2
    exit 1
  fi
  echo "  OK: forward-auth, header copy/strip, publicPaths, loginBypass, per-groupset instances, no authelia/ldap"
  touch "$out"
''
