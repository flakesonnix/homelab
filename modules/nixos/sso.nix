# LDAP-only browser authentication. Caddy is the only reverse proxy;
# Authelia verifies passwords against LLDAP, without OIDC, passkeys or codes.
# Each home.arpa host needs its own cookie domain (home.arpa is a public suffix).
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
  keyDir = "/var/lib/ldap-login/secrets";
  address = "127.0.0.1:${toString cfg.port}";
  defaultGroups = [
    "admins"
    "users"
  ];
  upstreamBlock = hc: ''
    reverse_proxy ${hc.upstream} {
      header_up Host ${hc.upstreamHost}
    }
  '';
  mkVhost =
    host: hc:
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
          handle /ldap/* {
            reverse_proxy ${address}
          }
          ${lib.optionalString (hc.loginBypassNetworks != [ ]) ''
            # Match the direct peer, never browser-supplied forwarding headers.
            @local remote_ip ${lib.concatStringsSep " " hc.loginBypassNetworks}
            handle @local {
              # Guests do not depend on LDAP. If a session is present, resolve
              # its identity without turning an expired cookie into a login wall.
              @session header Cookie *ldap_session=*
              reverse_proxy @session ${address} {
                method GET
                rewrite /ldap/api/authz/forward-auth
                header_up X-Forwarded-Method {method}
                header_up X-Forwarded-Uri {uri}
                header_up Accept application/json
                @authenticated status 2xx
                handle_response @authenticated {
                  request_header Remote-User {rp.header.Remote-User}
                  request_header Remote-Groups {rp.header.Remote-Groups}
                  request_header Remote-Email {rp.header.Remote-Email}
                  request_header Remote-Name {rp.header.Remote-Name}
                }
                handle_response {
                  request_header -Remote-User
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
              uri /ldap/api/authz/forward-auth
              copy_headers Remote-User Remote-Groups Remote-Email Remote-Name
            }
            ${upstreamBlock hc}
          }
        }
      '';
    };
in
{
  options.lucy.services.sso = {
    enable = lib.mkEnableOption "LDAP-only login through Caddy and Authelia";
    ldapAddress = lib.mkOption {
      type = lib.types.str;
      default = "ldap://10.8.0.12:3890";
    };
    baseDN = lib.mkOption {
      type = lib.types.str;
      default = "dc=home,dc=arpa";
    };
    bindDN = lib.mkOption {
      type = lib.types.str;
      default = "uid=admin,ou=people,dc=home,dc=arpa";
    };
    bindPasswordFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/secrets/lldap/admin-password";
      description = "Runtime credential; never evaluated or copied into the store.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 9091;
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
                description = "LDAP groups allowed to sign in to this host.";
              };
              publicPaths = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Deliberately public GET/HEAD endpoints only.";
              };
              loginBypassNetworks = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Direct client IP ranges allowed as guests, with optional LDAP session identity; forwarded headers are never trusted.";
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
        message = "LDAP login needs at least one protected host.";
      }
    ];

    systemd.services.ldap-login-keys = {
      description = "Create persistent LDAP login encryption keys";
      wantedBy = [ "multi-user.target" ];
      before = [ "authelia-ldap.service" ];
      requiredBy = [ "authelia-ldap.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "ldap-login";
        StateDirectoryMode = "0700";
        UMask = "0077";
      };
      path = [
        pkgs.coreutils
        pkgs.openssl
      ];
      script = ''
        install -d -m0700 ${keyDir}
        for key in session storage; do
          if [ ! -s ${keyDir}/"$key" ]; then
            openssl rand -hex 32 > ${keyDir}/"$key"
          fi
        done
      '';
    };

    services.authelia.instances.ldap = {
      enable = true;
      secrets = {
        # Password reset is disabled; there is deliberately no reset JWT/OIDC key.
        manual = true;
        sessionSecretFile = "${keyDir}/session";
        storageEncryptionKeyFile = "${keyDir}/storage";
      };
      environmentVariables.AUTHELIA_AUTHENTICATION_BACKEND_LDAP_PASSWORD_FILE = "%d/ldap-password";
      settings = {
        theme = "dark";
        log.level = "info";
        server.address = "tcp://${address}/ldap";
        authentication_backend = {
          password_reset.disable = true;
          password_change.disable = true;
          ldap = {
            implementation = "lldap";
            address = cfg.ldapAddress;
            base_dn = cfg.baseDN;
            user = cfg.bindDN;
            groups_filter = "(&(member={dn})(objectClass=groupOfNames))";
          };
        };
        # No other normal login methods, nor enrollment for extra factors.
        totp.disable = true;
        webauthn.disable = true;
        access_control = {
          default_policy = "deny";
          rules = map (host: {
            domain = host;
            policy = "one_factor";
            subject = map (group: "group:${group}") cfg.protectedHosts.${host}.allowedGroups;
          }) hosts;
        };
        session = {
          name = "ldap_session";
          same_site = "lax";
          inactivity = "24h";
          expiration = "7d";
          cookies = map (host: {
            domain = host;
            authelia_url = "https://${host}/ldap/";
            default_redirection_url = "https://${host}/";
          }) hosts;
        };
        storage.local.path = "/var/lib/authelia-ldap/db.sqlite3";
        notifier.filesystem.filename = "/var/lib/authelia-ldap/notifications.txt";
      };
    };
    systemd.services.authelia-ldap = {
      serviceConfig.LoadCredential = [ "ldap-password:${cfg.bindPasswordFile}" ];
      after = [ "ldap-login-keys.service" ];
      requires = [ "ldap-login-keys.service" ];
    };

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
