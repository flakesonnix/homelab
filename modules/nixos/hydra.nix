# Hydra komplett für die DevOps-microVM (mireo).
# Ersatz für den Stub in dotfiles modules/nixos/hydra.nix (der aktiviert
# services.hydra gar nicht). Optionen lucy.services.hydra.* kommen aus
# modules/nixos/lucy-services.nix (enable/dataDir/databaseName/User/
# databasePasswordSecret) — hier nur die zusätzlichen Felder.
#
# Datenbank: Default LOKALE PostgreSQL in dieser VM (Hydra-Modul legt
# User/DB automatisch an, Peer-Auth ohne Passwortdatei). Optional
# Shared-Postgres-VM per lucy.services.hydra.postgresHost (dann pgpass
# aus Secret devops/hydra-db-password, s. README).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.hydra;
  ldap = cfg.ldap;
in
{
  options.lucy.services.hydra = {
    hydraURL = lib.mkOption {
      type = lib.types.str;
      default = "https://hydra.home.arpa";
      description = "Base URL shown in mails/links (Caddy auf mireo terminiert TLS).";
    };

    postgresHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "10.8.0.28";
      description = "Shared-PostgreSQL-Host (mireo postgres-VM). null = lokale PG in dieser VM.";
    };

    builderHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "p53.home.arpa";
      description = ''
        Optionaler externer Builder (SSH, x86_64-linux) für schwere Jobs
        (NixBSD-Console-Image). Ohne: nur lokaler Builder in der VM.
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
      description = "Privater SSH-Schlüssel zum Builder (sops devops/hydra-builder-key).";
    };

    builderPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Host-Key des Builders (ssh-keyscan / vom Builder kopieren).";
    };

    ldap = {
      enable = lib.mkEnableOption "LDAP login against the homelab LLDAP" // {
        default = true;
      };

      server = lib.mkOption {
        type = lib.types.str;
        default = "ldap://10.8.0.12:3890";
        description = "LLDAP address (mireo lldap-VM). Plaintext nur im LAN/VLAN.";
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
        description = "LLDAP-Gruppe (cn) → Hydra-Rolle admin.";
      };

      devGroup = lib.mkOption {
        type = lib.types.str;
        default = "hydra_dev";
        description = "LLDAP-Gruppe (cn) → create-projects/eval-jobset/restart-jobs/cancel-build/bump-to-front.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Hydra hört plain auf 3000 (TLS macht Caddy auf mireo davor).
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
      dbUrl = lib.mkIf (cfg.postgresHost != null) (
        "postgres://${cfg.databaseUser}@${cfg.postgresHost}:5432/${cfg.databaseName}"
      );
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

    # Lokale PG-Daten auf der Hydra-Datenplatte statt Rootfs.
    services.postgresql.dataDir = lib.mkIf (cfg.postgresHost == null) ("${cfg.dataDir}/postgresql");

    # Externer Builder (p53): schwere Cross-Builds (NixBSD-Image) nicht
    # in der 4-vCPU-VM ackern lassen. Lokal bleibt immer aktivierbar.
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

    # Secrets aus dem virtiofs-Share stagen (wie im Stub) + abgeleitete
    # Dateien erzeugen: LLDAP-Bindpasswort-Datei für Config::General
    # include (relativ zu /var/lib/hydra/hydra.conf) und optional pgpass.
    systemd.services.hydra-secrets-setup = {
      description = "Stage Hydra secrets from virtiofs share";
      before = [
        "hydra-init.service"
        "hydra-server.service"
        "hydra-queue-runner.service"
        "hydra-evaluator.service"
      ];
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
        find /run/secrets/devops -maxdepth 1 -type f -print0 | while IFS= read -r -d "" f; do
          install -D -o hydra -g hydra -m0400 "$f" "/run/secrets/devops/$(basename "$f")"
        done
        ${lib.optionalString ldap.enable ''
          if [ -f /run/secrets/devops/hydra-ldap-bindpw ]; then
            printf 'bindpw = %s\n' "$(cat /run/secrets/devops/hydra-ldap-bindpw)" \
              > /var/lib/hydra/ldap-password.conf
            chown hydra:hydra /var/lib/hydra/ldap-password.conf
            chmod 0400 /var/lib/hydra/ldap-password.conf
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
    ];
  };
}
