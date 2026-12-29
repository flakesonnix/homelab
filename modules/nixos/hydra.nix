# Complete Hydra for the devops microVM (mireo). Options
# lucy.services.hydra.* (enable/dataDir/databaseName/databaseUser/
# databasePasswordSecret + Hydra-specific fields) are declared below.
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
  project = cfg.declarativeProject;
  # Repo path on the virtiofs share (for the system gitconfig below).
  declRepoPath = lib.removePrefix "file://" project.declValue;
  projectJson = pkgs.writeText "hydra-declarative-project.json" (
    builtins.toJSON {
      inherit (project) name description;
      displayname = project.displayName;
      enabled = true;
      visible = true;
      declarative = {
        file = project.declFile;
        type = project.declType;
        value = project.declValue;
      };
    }
  );
  projectDbUrl =
    "postgres://${cfg.databaseUser}@"
    + lib.optionalString (cfg.postgresHost != null) "${cfg.postgresHost}:5432"
    + lib.optionalString (cfg.postgresHost == null) "%2Frun%2Fpostgresql:5432"
    + "/${cfg.databaseName}?application_name=hydra-project-setup";
in
{
  options.lucy.services.hydra = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/hydra";
    };
    databaseName = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "hydra";
    };
    databaseUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "hydra";
    };
    databasePasswordSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "database/hydra";
    };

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

    builderTokenSecret = lib.mkOption {
      type = lib.types.str;
      default = "devops/hydra-builder-token";
      description = ''
        sops secret on the virtiofs share holding the shared builder
        authorization token. The queue runner accepts it via
        services.hydra.queueRunner.settings.tokenPaths; builders
        (services.hydra-builder on p53) present the same token from
        their own sops copy. Builders connect OUT to the runner via
        gRPC (queueRunner.grpc) — the runner no longer reads Nix
        build-machine files, so nix.buildMachines/SSH builders are
        dead config (machinesCount stayed 0 with them).
      '';
    };

    builderTokenFile = lib.mkOption {
      type = lib.types.path;
      default = "${secretsDir}/hydra-builder-token";
      description = "Staged copy of the builder token (hydra-secrets-setup), readable by hydra-queue-runner.";
    };

    adminUser = lib.mkOption {
      type = lib.types.str;
      default = "lucy";
      description = "Hydra local admin (break-glass; the SSO gateway is the primary login).";
    };

    adminPasswordSecret = lib.mkOption {
      type = lib.types.str;
      default = "devops/hydra-admin-password";
      description = "sops secret on the virtiofs share holding the Hydra admin password.";
    };

    adminPasswordFile = lib.mkOption {
      type = lib.types.path;
      default = "${secretsDir}/hydra-admin-password";
      description = "Staged copy of the admin password (hydra-secrets-setup).";
    };

    declarativeProject = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Hydra project name (e.g. nixbsd-p53).";
            };
            displayName = lib.mkOption {
              type = lib.types.str;
              description = "Project display name in the UI.";
            };
            description = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Project description.";
            };
            declFile = lib.mkOption {
              type = lib.types.str;
              description = "Jobset spec file inside the repo (e.g. hydra/jobsets.json).";
            };
            declType = lib.mkOption {
              type = lib.types.str;
              description = "Declarative input type (git for a local repo on the share).";
            };
            declValue = lib.mkOption {
              type = lib.types.str;
              description = "Declarative input value (e.g. file:///run/hydra-src/nixbsd-p53).";
            };
          };
        }
      );
      default = null;
      description = ''
        Declarative Hydra project, (re)created idempotently on every boot
        by hydra-declarative-project (admin login + API PUT). The hidden
        .jobsets jobset then derives the real jobsets from declFile.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Hydra listens plain on 3000 (mireo Caddy proxies http://hydra.home.arpa here).
    # 50051: queue-runner gRPC — builders (p53) dial IN to this VM.
    networking.firewall.allowedTCPPorts = [
      3000
      50051
    ];
    networking.firewall.interfaces."vm-devops" = {
      allowedTCPPorts = [
        3000
        50051
      ];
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
      # Builders connect out to the runner via gRPC (default binds
      # loopback only, where no builder can ever reach it). Token auth:
      # staged by hydra-secrets-setup from the virtiofs share.
      queueRunner = {
        grpc.address = "0.0.0.0";
        settings.tokenPaths = [ cfg.builderTokenFile ];
      };
      dbUrl = lib.mkIf (
        cfg.postgresHost != null
      ) "postgres://${cfg.databaseUser}@${cfg.postgresHost}:5432/${cfg.databaseName}";
    };

    # Local PG data on the Hydra data disk instead of the rootfs.
    services.postgresql.dataDir = lib.mkIf (cfg.postgresHost == null) "${cfg.dataDir}/postgresql";

    # /data/hydra is 0750 hydra:hydra — postgres needs +x to traverse it
    # to reach its data dir below.
    users.users.postgres.extraGroups = lib.mkIf (cfg.postgresHost == null) [ "hydra" ];

    # External builders (p53) run services.hydra-builder and connect
    # OUT to queueRunner.grpc above — do not re-add nix.buildMachines
    # here: the current queue runner ignores Nix build-machine files
    # entirely (services.hydra.buildMachinesFiles was removed), which
    # left it with machinesCount=0 and every nixbsd-p53 step aborted
    # as "unsupported". Their advertised systems (incl. the FreeBSD
    # cross target) live in the builder's own settings on p53.

    # Flake jobsets: the evaluator shells out to `nix flake metadata` /
    # nix-eval-jobs with a sanitized environment (no HOME-relative user
    # config is picked up), so the features must be in the system config.
    nix.settings.experimental-features = lib.mkIf (project != null) [
      "nix-command"
      "flakes"
    ];

    # Same story for libgit2 in the nix fetcher: the flake repo on the
    # virtiofs share is owned by the mireo host user, so without a system
    # safe.directory the fetch fails with "repository path ... is not
    # owned by current user" (the evaluator process itself may run with
    # HOME=/var/lib/hydra, but its nix subprocess does not inherit a
    # usable HOME gitconfig).
    environment.etc."gitconfig" =
      lib.mkIf (project != null && project.declType == "git" && lib.hasPrefix "file://" project.declValue)
        {
          text = ''
            [safe]
              directory = ${declRepoPath}
          '';
        };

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
        # Builder token for queueRunner.settings.tokenPaths. The runner
        # process runs as hydra-queue-runner (group hydra), so stage
        # group-readable for it — owner-only hydra would be EACCES.
        install -D -o hydra-queue-runner -g hydra -m0440 /run/secrets/${cfg.builderTokenSecret} ${cfg.builderTokenFile}
        ${lib.optionalString (project != null) ''
          install -D -o hydra -g hydra -m0400 /run/secrets/${cfg.adminPasswordSecret} ${cfg.adminPasswordFile}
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

    # (Re)create the declarative project via the Hydra API on every boot.
    # Login is cookie-based (JSON POST /login + Referer header — plain
    # Basic auth is rejected by this Hydra version), then PUT updates or
    # creates the project; the .jobsets jobset derives the real jobsets
    # from the spec file in the repo.
    systemd.services.hydra-declarative-project = lib.mkIf (project != null) {
      description = "Create/update declarative Hydra project ${project.name}";
      after = [
        "hydra-init.service"
        "hydra-server.service"
      ];
      wants = [ "hydra-server.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig.Type = "oneshot";
      serviceConfig.RemainAfterExit = true;
      serviceConfig.User = "hydra";
      environment = {
        HYDRA_CONFIG = "/var/lib/hydra/hydra.conf";
        HYDRA_DATA = "/var/lib/hydra";
        HYDRA_DATABASE_URL = projectDbUrl;
      }
      // lib.optionalAttrs (cfg.postgresHost != null) {
        PGPASSFILE = "/var/lib/hydra/pgpass";
      };
      path = [
        pkgs.curl
        pkgs.jq
      ];
      script = ''
        set -eu
        ${config.services.hydra.package}/bin/hydra-create-user ${cfg.adminUser} \
          --password "$(cat ${cfg.adminPasswordFile})" \
          --wipe-roles --role admin
        for _ in $(seq 1 60); do
          curl -fsS -o /dev/null http://127.0.0.1:3000/ && break
          sleep 1
        done
        cookies=$(mktemp)
        trap 'rm -f "$cookies"' EXIT
        curl -fsS -c "$cookies" \
          -H 'Content-Type: application/json' \
          -H 'Referer: http://127.0.0.1:3000/' \
          --data "$(jq -cn --arg u '${cfg.adminUser}' --arg p "$(cat ${cfg.adminPasswordFile})" \
            '{username: $u, password: $p}')" \
          http://127.0.0.1:3000/login >/dev/null
        curl -fsS -b "$cookies" -X PUT \
          -H 'Content-Type: application/json' \
          -H 'Accept: application/json' \
          -H 'Referer: http://127.0.0.1:3000/' \
          --data @${projectJson} \
          http://127.0.0.1:3000/project/${project.name} >/dev/null
        echo "declarative Hydra project ${project.name} is present"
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
