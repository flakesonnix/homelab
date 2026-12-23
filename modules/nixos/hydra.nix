# Complete Hydra for the devops microVM (mireo). Options
# lucy.services.hydra.* come from modules/nixos/lucy-services.nix
# (enable/dataDir/databaseName/User/databasePasswordSecret) — only the
# additional fields live here.
#
# Database: default LOCAL PostgreSQL in this VM (the Hydra module creates
# user/DB automatically, peer auth without a password file). Optional
# shared-postgres VM via lucy.services.hydra.postgresHost (then pgpass
# from secret devops/hydra-db-password).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.hydra;
  # Staged copies of the virtiofs secrets (same pattern as
  # woodpecker-secrets-setup in woodpecker.nix). The share itself is
  # read-only, so staging must never target the share path.
  secretsDir = "/run/hydra-secrets";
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
      default = "${secretsDir}/hydra-builder-key";
      description = "Private SSH key for the builder (sops devops/hydra-builder-key).";
    };

    builderPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Builder host key (from ssh-keyscan / copy from the builder).";
    };
  };

  config = lib.mkIf cfg.enable {
    # Hydra listens plain on 3000 (mireo Caddy proxies http://hydra.home.arpa here).
    networking.firewall.allowedTCPPorts = [ 3000 ];
    networking.firewall.interfaces."vm-devops" = {
      allowedTCPPorts = [ 3000 ];
    };

    # Browser access (hydra.home.arpa) is gated by the SSO gateway;
    # Hydra local users remain as break-glass (admin).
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
    # derived file: optional pgpass (shared-postgres only).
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
        mkdir -p ${secretsDir} /var/lib/hydra
        ${lib.optionalString (cfg.postgresHost == null) ''
          # PG data dir must exist before postgresql.service namespace
          # setup (RequiresMountsFor + ReadWritePaths bind-mount it and
          # fail with 226/NAMESPACE when missing). tmpfiles alone is not
          # enough: tmpfiles-setup can run before the data volume is
          # mounted and then be shadowed by the mount. This unit runs
          # after local-fs (multi-user) and before postgresql (above).
          install -d -o postgres -g postgres -m0700 ${cfg.dataDir}/postgresql
          # Upstream hydra-init guards createuser/createdb with a
          # .db-created marker in /var/lib/hydra. The microVM rootfs is
          # ephemeral, but PGDATA on ${cfg.dataDir} persists — so from the
          # second boot the marker is gone while the hydra role already
          # exists and createuser fails. Symlink the marker onto the
          # data volume so it survives reboots; hydra-db-marker (below)
          # touches the target when role+DB already exist but the marker
          # was never reached (createuser aborts before touch). First
          # boot unchanged: target absent, upstream creates role+DB.
          ln -sfn ${cfg.dataDir}/.db-created /var/lib/hydra/.db-created
        ''}
        # Stage by explicit filename (as woodpecker-secrets-setup does):
        # the destination must not be the read-only virtiofs share
        # itself (install onto the same file fails), and directory
        # listing (find/ls) is unreliable on this share in the guest.
        ${lib.optionalString (cfg.builderHost != null) ''
          install -D -o hydra -g hydra -m0400 /run/secrets/devops/hydra-builder-key ${secretsDir}/hydra-builder-key
        ''}
        ${lib.optionalString (cfg.postgresHost != null) ''
          if [ -f /run/secrets/devops/hydra-db-password ]; then
            install -D -o hydra -g hydra -m0400 /run/secrets/devops/hydra-db-password ${secretsDir}/hydra-db-password
            printf '%s:5432:%s:%s:%s\n' '${cfg.postgresHost}' '${cfg.databaseName}' \
              '${cfg.databaseUser}' "$(cat ${secretsDir}/hydra-db-password)" \
              > /var/lib/hydra/pgpass
            cp /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
            chown hydra:hydra /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
            chmod 0400 /var/lib/hydra/pgpass /var/lib/hydra/pgpass-www
          fi
        ''}
      '';
    };

    # If PGDATA already contains the hydra role+DB but the .db-created
    # marker target is missing (see symlink in hydra-secrets-setup),
    # create it after PostgreSQL is up and before hydra-init, whose
    # createuser would otherwise fail on the existing role before ever
    # touching the marker. No-op on first boot (role absent).
    systemd.services.hydra-db-marker = lib.mkIf (cfg.postgresHost == null) {
      description = "Persist hydra-init .db-created marker when role+DB already exist";
      after = [ "postgresql.service" ];
      before = [ "hydra-init.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.util-linux ]; # runuser
      serviceConfig.Type = "oneshot";
      serviceConfig.RemainAfterExit = true;
      script = ''
        set -eu
        pg=${config.services.postgresql.package}/bin
        for _ in $(seq 1 30); do
          $pg/pg_isready -q && break
          sleep 1
        done
        role=$(runuser -u postgres -- $pg/psql -d postgres -tAc \
          "SELECT 1 FROM pg_roles WHERE rolname = '${cfg.databaseUser}'")
        db=$(runuser -u postgres -- $pg/psql -d postgres -tAc \
          "SELECT 1 FROM pg_database WHERE datname = '${cfg.databaseName}'")
        if [ "$role" = 1 ] && [ "$db" = 1 ]; then
          touch ${cfg.dataDir}/.db-created
        fi
      '';
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 hydra hydra - -"
    ]
    # Declarative baseline; hydra-secrets-setup re-creates this after the
    # volume mount in case tmpfiles ran before it (see there).
    ++ lib.optional (cfg.postgresHost == null) "d ${cfg.dataDir}/postgresql 0700 postgres postgres - -";
  };
}
