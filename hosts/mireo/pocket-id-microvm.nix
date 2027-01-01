# OIDC identity provider for the homelab (microVM on br0, Pocket ID v2).
# Native Pocket ID users/groups are the source of truth (no LDAP sync);
# passkeys are the primary login. Pocket ID issues OIDC for apps
# (oauth2-proxy gateway, Grafana, Mastodon, Matrix).
#
# Secrets:
# - ENCRYPTION_KEY is generated on first boot into the data volume
#   (mkKeyGenService, same pattern as grafana secret.key) — never in the
#   store, stable across reboots. Do NOT rotate while the DB lives.
# - STATIC_API_KEY is rendered via a sops template into
#   /run/secrets/rendered/pocket-id/ and staged to tmpfs below
#   (EOPNOTSUPP-safe); used to create OIDC clients by API.
#
# Bootstrap order (one-time, Pocket ID has a UI setup wizard):
# 1. deploy mireo (VM + Caddy vhost http://pocket-id.home.arpa come up)
# 2. open Pocket ID UI (https://pocket-id.home.arpa / public
#    https://id.helianthus.jetzt), create the first admin
# 3. create groups `admins` and `users`, add users to them
# 4. Settings → OIDC Clients: create clients `homelab` (oauth2-proxy
#    gateway, redirect https://<host>/sso/oauth2/callback per protected
#    host, scopes openid/email/profile/groups), `grafana`, `mastodon`,
#    and `matrix` (each with its app's redirect URI). Client secrets
#    are already in sops (sso/oauth2-proxy-client-secret,
#    grafana/oidc-client-secret, mastodon/oidc-client-secret, etc.).
{
  config,
  pkgs,
  frameworkLib,
  ...
}:
let
  inherit (frameworkLib.helpers.secretKeys) mkKeyGenService;
  vmIp = (import ./vm-ips.nix).pocket-id;
in
{
  # STATIC_API_KEY is only supported as a plain env var in Pocket ID 2.19
  # (no _FILE variant), so render a tiny env file via sops instead of putting
  # the key in the Nix store; used to create the `homelab` OIDC client by API.
  sops.templates."pocket-id/environment" = {
    # Explicit path: share source is /run/secrets/rendered/pocket-id
    # (sops-nix default path changed across versions, see
    # communication-microvm.nix).
    path = "/run/secrets/rendered/pocket-id/environment";
    content = "STATIC_API_KEY=${config.sops.placeholder."pocket-id/static-api-key"}\n";
  };
  imports = [
    (import ./mk-microvm.nix {
      name = "pocket-id";
      ip = vmIp;
      mem = 512;
      vcpu = 1;
      tcpPorts = [
        22
        1411
      ];
      volumes = [
        {
          image = "pocket-id-data.img";
          mountPoint = "/var/lib/pocket-id";
          size = 512;
          user = "pocket-id";
          group = "pocket-id";
        }
      ];
      shares = [
        {
          tag = "pocket-id-secrets";
          source = "/run/secrets/rendered/pocket-id";
          mountPoint = "/run/secrets/pocket-id";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          (mkKeyGenService {
            serviceName = "pocket-id";
            secretFile = "/var/lib/pocket-id/encryption.key";
            user = "pocket-id";
            group = "pocket-id";
            bytes = 32;
            format = "base64";
            # Self-heal stale root-owned keys (same phenomenon as grafana
            # 2026-09-14: service user can't read root-owned key file).
            extraCommands = "chown pocket-id:pocket-id /var/lib/pocket-id/encryption.key";
          })
        ];
        # Stage the host-rendered secrets into guest tmpfs
        # (direct virtiofs reads fail for some tools; root stages once,
        # pocket-id only ever sees /run/pocket-id).
        systemd.services.pocket-id-secrets-setup = {
          description = "Stage Pocket ID secrets from virtiofs share into tmpfs";
          before = [ "pocket-id.service" ];
          requiredBy = [ "pocket-id.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            mkdir -p /run/pocket-id
            install -D -o pocket-id -g pocket-id -m0400 \
              /run/secrets/pocket-id/environment /run/pocket-id/environment
          '';
        };
        # Self-heal UID drift on the data volume: DB files were created
        # 2026-09-18 as UID 998 (pocket-id at the time); a later sysusers
        # reallocation gave 998 to nscd and 997 to pocket-id, so SQLite
        # failed CANTOPEN ("unable to open database file (14)") and the
        # service crash-looped (found 2027-01-01, DB stranded since
        # 2026-12-28). Re-chown on every boot; cheap on the 512M volume.
        systemd.services.pocket-id-data-setup = {
          description = "Heal Pocket ID data ownership (UID drift self-heal)";
          before = [ "pocket-id.service" ];
          requiredBy = [ "pocket-id.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            if [ -d /var/lib/pocket-id/data ]; then
              chown -R pocket-id:pocket-id /var/lib/pocket-id/data
            fi
          '';
        };
        services.pocket-id = {
          enable = true;
          environmentFile = "/run/pocket-id/environment";
          settings = {
            # Public issuer domain (VPS reverse-proxies helianthus.jetzt here).
            # Mastodon's native OIDC login on cuddles.jetzt uses this URL;
            # pocket-id.home.arpa stays as a LAN alias for the UI.
            APP_URL = "https://id.helianthus.jetzt";
            TRUST_PROXY = true;
            ANALYTICS_DISABLED = true;
            UI_CONFIG_DISABLED = true;
            # Default Pocket ID port; kept explicit so Caddy (settings.nix)
            # and Grafana oauth endpoints can't drift apart silently.
            PORT = "1411";
          };
          credentials = {
            ENCRYPTION_KEY = "/var/lib/pocket-id/encryption.key";
          };
        };
      };
    })
  ];
}
