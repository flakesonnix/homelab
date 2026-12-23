# Complete Hydra for the devops microVM (mireo).
# Replacement for the stub in dotfiles modules/nixos/hydra.nix (which does
# not enable services.hydra at all). Options lucy.services.hydra.* come from
# modules/nixos/lucy-services.nix (enable/dataDir/databaseName/User/
# databasePasswordSecret) — only the additional fields live here.
#
# Database: default LOCAL PostgreSQL in this VM (the Hydra module creates
# user/DB automatically, peer auth without a password file). Optional
# shared-postgres VM via lucy.services.hydra.postgresHost (then pgpass
# from secret devops/hydra-db-password, see README).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.hydra;
  inherit (cfg) ldap;
in
{
  options.lucy.services.hydra = {
    hydraURL = lib.mkOption {
      type = lib.types.str;
      default = "http://hydra.home.arpa";
      description = "Base URL shown in mails/links (plain HTTP via Caddy on mireo, LAN only).";
    };

    postgresHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "10.8.0.28";
      description = "Shared PostgreSQL host (mireo postgres VM). null = local PG in this VM.";
    };

    builderHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "p53.home.arpa";
      description = ''
        Optional external builder (SSH, x86_64-linux) for heavy jobs
        (NixBSD console image). Without: local builder in the VM only.
      '';
    };

    builderUser = lib.mkOption {
      type = lib.types.str;
      default = "hydra-builder";
      description = "SSH-User auf dem externen Builder (trusted-users in Nix).";
    };

    builderKeyFile = lib.mkOption {
      type = lib.types.path;
      default = "/run/secrets/devops/hydra-builder-key";
      description = "Private SSH key for the builder (sops devops/hydra-builder-key).";
    };

    builderPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Builder host key (from ssh-keyscan / copy from the builder).";
    };

    ldap = {
      enable = lib.mkEnableOption "LDAP login against the homelab LLDAP" // {
        default = true;
      };

      server = lib.mkOption {
        type = lib.types.str;
        default = "ldap://10.8.0.12:3890";
        description = "LLDAP address (mireo lldap VM). Plaintext on the LAN/VLAN only.";
      };

      baseDN = lib.mkOption {
        type = lib.types.str;
        default = "dc=home,dc=arpa";
      };

      bindDN = lib.mkOption {
        type = lib.types.str;
        default = "uid=admin,ou=people,dc=home,dc=arpa";
      };

      adminGroup = lib.mkOption {
        type = lib.types.str;
        default = "hydra_admin";
        description = "LLDAP group (cn) → Hydra role admin.";
      };

      devGroup = lib.mkOption {
        type = lib.types.str;
        default = "hydra_dev";
        description = "LLDAP group (cn) → create-projects/eval-jobset/restart-jobs/cancel-build/bump-to-front.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Hydra listens plain on 3000 (mireo Caddy proxies http://hydra.home.arpa here).
    networking.firewall.allowedTCPPorts = [ 3000 ];
    networking.firewall.interfaces."vm-devops" = {
      allowedTCPPorts = [ 3000 ];
    };

    services.hydra = {
      enable = true;
      inherit (cfg) hydraURL;
      notificationSender = "hydra@home.arpa";
      listenHost = "*";
      port = 3000;
      minimumDiskFree = 2; # GiB
      useSubstitutes = false;
      dbUrl = lib.mkIf (
        cfg.postgresHost != null
      ) "postgres://${cfg.databaseUser}@${cfg.postgresHost}:5432/${cfg.databaseName}";
      extraConfig = lib.optionalString ldap.enable ''
        <ldap>
          <config>
            <credential>
              class = Password
              password_field = password
              password_type = self_check
            </credential>
            <store>
              class = LDAP
              ldap_server = ${ldap.server}
              <ldap_server_options>
                timeout = 30
              </ldap_server_options>
              binddn = "${ldap.bindDN}"
              include ldap-password.conf
              start_tls = 0
              user_basedn = "${ldap.baseDN}"
              user_filter = "(&(objectClass=inetOrgPerson)(uid=%s))"
              user_scope = sub
              user_field = uid
              use_roles = 1
              role_basedn = "ou=groups,${ldap.baseDN}"
              role_filter = "(&(objectClass=groupOfNames)(member=%s))"
              role_scope = one
              role_field = cn
              role_value = dn
            </store>
          </config>
          <role_mapping>
            ${ldap.adminGroup} = admin
            ${ldap.devGroup} = create-projects
            ${ldap.devGroup} = eval-jobset
            ${ldap.devGroup} = restart-jobs
            ${ldap.devGroup} = cancel-build
            ${ldap.devGroup} = bump-to-front
          </role_mapping>
        </ldap>
      '';
    };

    # Local PG data on the Hydra data disk instead of the rootfs.
    services.postgresql.dataDir = lib.mkIf (cfg.postgresHost == null) "${cfg.dataDir}/postgresql";

    # /data/hydra is 0750 hydra:hydra — postgres needs +x to traverse it
    # to reach its data dir below.
    users.users.postgres.extraGroups = lib.mkIf (cfg.postgresHost == null) [ "hydra" ];

    # External builder (p53): do not let heavy cross-builds (NixBSD image)
    # pound away in the 4-vCPU VM. Local builder always remains available.
    nix.buildMachines = lib.optional (cfg.builderHost != null) (
      {
        hostName = cfg.builderHost;
        systems = [ "x86_64-linux" ];
        maxJobs = 4;
        speedFactor = 2;
        supportedFeatures = [
          "kvm"
          "big-parallel"
        ];
        sshUser = cfg.builderUser;
        sshKey = cfg.builderKeyFile;
        protocol = "ssh-ng";
      }
      // lib.optionalAttrs (cfg.builderPublicKey != "") {
        publicHostKey = cfg.builderPublicKey;
      }
    );

    # Stage secrets from the virtiofs share (as in the stub) + generate
    # derived files: LLDAP bind password file for the Config::General
    # include (relative to /var/lib/hydra/hydra.conf) and optional pgpass.
    systemd.services.hydra-secrets-setup = {
      description = "Stage Hydra secrets from virtiofs share";
      before = [
        "hydra-init.service"
        "hydra-server.service"
        "hydra-queue-runner.service"
        "hydra-evaluator.service"
      ]
      # Also before PostgreSQL when local: the setup script creates the
      # PG data dir (see below), which the namespace setup of
      # postgresql.service needs to exist (RequiresMountsFor).
      ++ lib.optional (cfg.postgresHost == null) "postgresql.service";
      requiredBy = [
        "hydra-server.service"
        "hydra-queue-runner.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig.Type = "oneshot";
      serviceConfig.RemainAfterExit = true;
      script = ''
        set -eu
        mkdir -p /run/secrets/database /run/secrets/devops /var/lib/hydra
        ${lib.optionalString (cfg.postgresHost == null) ''
          # PG data dir must exist before postgresql.service namespace
          # setup (RequiresMountsFor + ReadWritePaths bind-mount it and
          # fail with 226/NAMESPACE when missing). tmpfiles alone is not
          # enough: tmpfiles-setup can run before the data volume is
          # mounted and then be shadowed by the mount. This unit runs
          # after local-fs (multi-user) and before postgresql (above).
          install -d -o postgres -g postgres -m0700 ${cfg.dataDir}/postgresql
        ''}
        find /run/secrets/devops -maxdepth 1 -type f -print0 | while IFS= read -r -d "" f; do
          install -D -o hydra -g hydra -m0400 "$f" "/run/secrets/devops/$(basename "$f")"
        done
        ${lib.optionalString ldap.enable ''
          # Fail loud instead of letting hydra-server crash-loop on the
          # missing Config::General include below (ldap-password.conf).
          if [ -f /run/secrets/devops/hydra-ldap-bindpw ]; then
            printf 'bindpw = %s\n' "$(cat /run/secrets/devops/hydra-ldap-bindpw)" \
              > /var/lib/hydra/ldap-password.conf
            chown hydra:hydra /var/lib/hydra/ldap-password.conf
            chmod 0400 /var/lib/hydra/ldap-password.conf
          else
            echo "hydra-secrets-setup: LDAP enabled but devops/hydra-ldap-bindpw is missing (stale virtiofs secrets share? restart the VM/virtiofsd)" >&2
            exit 1
          fi
        ''}
        ${lib.optionalString (cfg.postgresHost != null) ''
          if [ -f /run/secrets/devops/hydra-db-password ]; then
            printf '%s:5432:%s:%s:%s\n' '${cfg.postgresHost}' '${cfg.databaseName}' \
              '${cfg.databaseUser}' "$(cat /run/secrets/devops/hydra-db-password)" \
              > /var/lib/hydra/pgpass
            cp /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
            chown hydra:hydra /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
            chmod 0400 /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
          fi
        ''}
      '';
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 hydra hydra - -"
    ]
    # Declarative baseline; hydra-secrets-setup re-creates this after the
    # volume mount in case tmpfiles ran before it (see there).
    ++ lib.optional (cfg.postgresHost == null) (
      "d ${cfg.dataDir}/postgresql 0700 postgres postgres - -"
    );
  };
}
