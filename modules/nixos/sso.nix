# Pocket ID OIDC browser authentication. Caddy is the only reverse proxy;
# oauth2-proxy verifies sessions against Pocket ID in forward-auth mode,
# without LDAP. One oauth2-proxy instance serves each distinct
# allowedGroups set (the nixpkgs oauth2-proxy module is a singleton, so
# instances are plain systemd services named oauth2-proxy-sso-<index>;
# index follows the sorted group-set keys, instance address port is
# cfg.port + index). Each home.arpa host needs its own cookie domain
# (home.arpa is a public suffix); all instances share one cookie secret,
# so a session issued on one host is accepted on another host whose
# instance allows the user's groups.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.sso;
  certs = import ../../lib/certs.nix;
  hosts = lib.attrNames cfg.protectedHosts;
  keyDir = "/var/lib/sso/secrets";
  defaultGroups = [
    "admins"
    "users"
  ];

  normalizeGroups = groups: lib.sort (a: b: a < b) groups;
  groupKey = groups: lib.concatStringsSep "," (normalizeGroups groups);
  # Hosts grouped by normalized allowedGroups set; attrNames is sorted,
  # which fixes the deterministic instance index (and thus port) order.
  groupedHosts = lib.groupBy (host: groupKey cfg.protectedHosts.${host}.allowedGroups) hosts;
  instanceKeys = lib.attrNames groupedHosts;
  instances = lib.imap0 (index: key: {
    name = "sso-${toString index}";
    unit = "oauth2-proxy-sso-${toString index}";
    inherit index key;
    groups = normalizeGroups cfg.protectedHosts.${lib.head groupedHosts.${key}}.allowedGroups;
    groupHosts = groupedHosts.${key};
    port = cfg.port + index;
    address = "127.0.0.1:${toString (cfg.port + index)}";
  }) instanceKeys;
  instanceForHost =
    host:
    let
      key = groupKey cfg.protectedHosts.${host}.allowedGroups;
    in
    lib.findFirst (inst: inst.key == key) null instances;

  # oauth2-proxy flags. --redirect-url is deliberately omitted: in
  # reverse-proxy mode oauth2-proxy derives the per-host callback
  # https://<host>/sso/oauth2/callback from the request (proxy-prefix
  # /sso/oauth2), so the Pocket ID client needs that redirect URI
  # registered for every protected host. --upstream=static://202 because
  # Caddy is the real upstream; instances only serve the auth endpoints
  # (forward-auth returns 202 on success). --set-xauthrequest makes the
  # /auth response carry X-Auth-Request-User/-Email/-Preferred-Username/
  # -Groups, which Caddy copies onto the upstream request.
  oauth2Flags =
    inst:
    lib.concatStringsSep " " (
      [
        "--provider='oidc'"
        "--oidc-issuer-url='${cfg.oidcIssuerUrl}'"
        "--client-id='${cfg.clientId}'"
        "--client-secret-file=%d/client-secret"
        "--cookie-secret-file=%d/cookie-secret"
        "--cookie-secure=true"
        "--email-domain='*'"
        "--scope='openid email profile groups'"
        "--oidc-groups-claim='groups'"
        "--http-address='${inst.address}'"
        "--proxy-prefix='/sso/oauth2'"
        "--reverse-proxy=true"
        "--trusted-proxy-ip='127.0.0.1'"
        "--trusted-proxy-ip='::1'"
        "--set-xauthrequest=true"
        "--upstream='static://202'"
      ]
      ++ map (group: "--allowed-group='${group}'") inst.groups
      ++ map (host: "--whitelist-domain='${host}'") inst.groupHosts
    );

  upstreamBlock = hc: ''
    reverse_proxy ${hc.upstream} {
      header_up Host ${hc.upstreamHost}
    }
  '';
  mkVhost =
    host: hc:
    let
      inherit (instanceForHost host) address;
    in
    lib.nameValuePair "https://${host}" {
      extraConfig = ''
        tls ${cfg.tlsConfig}
        route {
          # Never trust identity headers supplied by the browser.
          request_header -Remote-User
          request_header -Remote-Groups
          request_header -Remote-Email
          request_header -Remote-Name
          request_header -X-Forwarded-User
          request_header -X-Auth-Request-User
          request_header -X-Auth-Request-Email
          request_header -X-Auth-Request-Preferred-Username
          request_header -X-Auth-Request-Groups
          handle /sso/* {
            reverse_proxy ${address} {
              header_up X-Real-IP {remote_host}
              header_up X-Forwarded-Uri {uri}
            }
          }
          ${lib.optionalString (hc.loginBypassNetworks != [ ]) ''
            # Match the direct peer, never browser-supplied forwarding headers.
            @local remote_ip ${lib.concatStringsSep " " hc.loginBypassNetworks}
            handle @local {
              # Guests do not depend on SSO. If a session is present, resolve
              # its identity without turning an expired cookie into a login wall.
              @session header Cookie *_oauth2_proxy=*
              reverse_proxy @session ${address} {
                method GET
                rewrite /sso/oauth2/auth
                header_up X-Real-IP {remote_host}
                header_up X-Forwarded-Method {method}
                header_up X-Forwarded-Uri {uri}
                @authenticated status 2xx
                handle_response @authenticated {
                  request_header Remote-User {http.reverse_proxy.header.X-Auth-Request-User}
                  request_header Remote-Groups {http.reverse_proxy.header.X-Auth-Request-Groups}
                  request_header Remote-Email {http.reverse_proxy.header.X-Auth-Request-Email}
                  request_header Remote-Name {http.reverse_proxy.header.X-Auth-Request-Preferred-Username}
                }
                handle_response {
                  request_header -Remote-User
                  request_header -Remote-Groups
                  request_header -Remote-Email
                  request_header -Remote-Name
                }
              }
              ${upstreamBlock hc}
            }
          ''}
          ${lib.optionalString (hc.publicPaths != [ ]) ''
            @public {
              method GET HEAD
              path ${lib.concatStringsSep " " hc.publicPaths}
            }
            handle @public {
              ${upstreamBlock hc}
            }
          ''}
          handle {
            forward_auth ${address} {
              uri /sso/oauth2/auth
              header_up X-Real-IP {remote_host}
              copy_headers X-Auth-Request-User X-Auth-Request-Email X-Auth-Request-Preferred-Username X-Auth-Request-Groups
              @error status 401
              handle_response @error {
                redir * /sso/oauth2/sign_in?rd={scheme}://{host}{uri}
              }
            }
            request_header Remote-User {http.request.header.X-Auth-Request-User}
            request_header Remote-Groups {http.request.header.X-Auth-Request-Groups}
            request_header Remote-Email {http.request.header.X-Auth-Request-Email}
            request_header Remote-Name {http.request.header.X-Auth-Request-Preferred-Username}
            ${upstreamBlock hc}
          }
        }
      '';
    };
in
{
  options.lucy.services.sso = {
    enable = lib.mkEnableOption "Pocket ID OIDC login through Caddy and oauth2-proxy";
    oidcIssuerUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://id.helianthus.jetzt";
    };
    clientId = lib.mkOption {
      type = lib.types.str;
      default = "homelab";
    };
    clientSecretFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/secrets/sso/oauth2-proxy-client-secret";
      description = "Runtime credential; never evaluated or copied into the store.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 9091;
      description = "Base port; each oauth2-proxy-sso-<index> instance listens on port + index over the sorted distinct allowedGroups sets.";
    };
    tlsConfig = lib.mkOption {
      type = lib.types.str;
      default = "${certs.wildcardCertPath} ${certs.wildcardKeyPath}";
      description = "Caddy TLS arguments (internal only for isolated tests).";
    };
    protectedHosts = lib.mkOption {
      default = { };
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }: {
            options = {
              upstream = lib.mkOption {
                type = lib.types.str;
              };
              upstreamHost = lib.mkOption {
                type = lib.types.str;
                default = name;
              };
              allowedGroups = lib.mkOption {
                type = lib.types.nonEmptyListOf lib.types.str;
                default = defaultGroups;
                description = "Pocket ID groups allowed to sign in to this host.";
              };
              publicPaths = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Deliberately public GET/HEAD endpoints only.";
              };
              loginBypassNetworks = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Direct client IP ranges allowed as guests, with optional SSO session identity; forwarded headers are never trusted.";
              };
            };
          }
        )
      );
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = hosts != [ ];
        message = "SSO login needs at least one protected host.";
      }
    ];

    users.users.oauth2-proxy = {
      description = "OAuth2 Proxy";
      isSystemUser = true;
      group = "oauth2-proxy";
    };
    users.groups.oauth2-proxy = { };

    systemd.services = {
      sso-keys = {
        description = "Create persistent SSO cookie secret";
        wantedBy = [ "multi-user.target" ];
        before = map (inst: "${inst.unit}.service") instances;
        requiredBy = map (inst: "${inst.unit}.service") instances;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "sso";
          StateDirectoryMode = "0700";
          UMask = "0077";
        };
        path = [
          pkgs.coreutils
          pkgs.openssl
        ];
        # oauth2-proxy requires the secret to base64-decode to 16/24/32
        # bytes; a 64-char hex string would be taken raw and rejected.
        # Emit base64url (no padding/newline) of 32 random bytes instead.
        script = ''
          install -d -m0700 ${keyDir}
          if [ ! -s ${keyDir}/cookie-secret ]; then
            openssl rand 32 | base64 | tr '+/' '-_' | tr -d '\n=' > ${keyDir}/cookie-secret
          fi
        '';
      };
    }
    // lib.listToAttrs (
      map (inst: {
        name = inst.unit;
        value = {
          description = "oauth2-proxy SSO instance ${inst.name} for groups ${inst.key}";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "sso-keys.service"
          ];
          requires = [ "sso-keys.service" ];
          serviceConfig = {
            User = "oauth2-proxy";
            Group = "oauth2-proxy";
            Restart = "always";
            ExecStart = "${lib.getExe pkgs.oauth2-proxy} ${oauth2Flags inst}";
            LoadCredential = [
              "client-secret:${cfg.clientSecretFile}"
              "cookie-secret:${keyDir}/cookie-secret"
            ];
          };
        };
      }) instances
    );

    services.caddy.virtualHosts = lib.mkMerge [
      (lib.mapAttrs' mkVhost cfg.protectedHosts)
      (lib.mapAttrs' (
        host: _:
        lib.nameValuePair "http://${host}" {
          extraConfig = "redir https://${host}{uri} 308";
        }
      ) cfg.protectedHosts)
    ];
  };
}
