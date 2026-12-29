# Woodpecker CI server + local agent for the devops microVM (mireo).
# Wraps upstream services.woodpecker-server / services.woodpecker-agents.
# All lucy.services.woodpecker.* options (base fields
# enable/dataDir/database*/secretSecret plus host/adminUser/agent.*)
# are declared in this file.
#
# Auth: GitHub OAuth2 app (WOODPECKER_GITHUB), registration closed
# (WOODPECKER_OPEN=false), only cfg.adminUser gets in.
# DB: embedded SQLite under cfg.dataDir/server (the database* options are
# currently unused; the shared-postgres woodpecker DB stays provisioned
# in data/services but unconnected).
# Agent: local (host) backend — pipeline steps run directly on this VM
# (trusted, single-owner), so the Nix daemon and p53 remote builder
# configured for Hydra in this VM are reused as-is.
#
# Secrets (sops on mireo host, staged from the devops-secrets virtiofs
# share by woodpecker-secrets-setup into /run/woodpecker-secrets):
#   devops/woodpecker-agent-secret    (server+agent system token)
#   devops/woodpecker-grpc-secret     (server gRPC JWT signing)
#   devops/github-oauth-client-id     (GitHub OAuth2 app)
#   devops/github-oauth-client-secret (GitHub OAuth2 app)
# EnvironmentFiles are read by the systemd manager (root), so the
# DynamicUser server never opens the secret files itself.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.woodpecker;
  secretsDir = "/run/woodpecker-secrets";
in
{
  options.lucy.services.woodpecker = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/woodpecker";
    };

    databaseName = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "woodpecker";
    };

    databaseUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "woodpecker";
    };

    databasePasswordSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "database/woodpecker";
    };

    secretSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "devops/woodpecker-secret";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "https://ci.gelbetasse.org";
      description = "Public Woodpecker URL (GitHub OAuth callback + webhooks; TLS terminates on the gelbetasse VPS and is proxied over Tailscale to mireo Caddy).";
    };

    adminUser = lib.mkOption {
      type = lib.types.str;
      default = "flakesonnix";
      description = "GitHub login granted Woodpecker admin (also the only synced repo owner).";
    };

    agent.enable = lib.mkEnableOption "local Woodpecker agent on this host (host backend)" // {
      default = true;
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 8000 ];
    networking.firewall.interfaces."vm-devops" = {
      allowedTCPPorts = [ 8000 ];
    };

    users = {
      groups.woodpecker-agent = { };
      users.woodpecker-agent = {
        isSystemUser = true;
        group = "woodpecker-agent";
        home = "${cfg.dataDir}/agent";
        createHome = false;
        description = "Woodpecker local agent";
      };
      groups.woodpecker = { };
      users.woodpecker = {
        isSystemUser = true;
        group = "woodpecker";
        home = "${cfg.dataDir}/server";
        createHome = false;
        description = "Woodpecker server";
      };
    };

    services.woodpecker-server = {
      enable = true;
      environment = {
        WOODPECKER_HOST = cfg.host;
        WOODPECKER_OPEN = "false";
        WOODPECKER_ADMIN = cfg.adminUser;
        WOODPECKER_REPO_OWNERS = cfg.adminUser;
        WOODPECKER_GITHUB = "true";
        WOODPECKER_DATABASE_DATASOURCE = "${cfg.dataDir}/server/woodpecker.sqlite3";
        WOODPECKER_DISABLE_USER_AGENT_REGISTRATION = "true";
      };
      environmentFile = [ "${secretsDir}/woodpecker-server.env" ];
    };

    # Server state on the woodpecker data volume instead of /var/lib.
    # Static user like the agent below: upstream's DynamicUser +
    # StateDirectoryMode=0700 cannot CHDIR into the volume's server/
    # dir (owned root:root 0750 from image creation; the dynamic
    # mapped uid gets "others" = no permissions) and restart-looped
    # forever with 200/CHDIR. Ownership of the on-volume dirs is
    # fixed after the mounts by woodpecker-secrets-setup (tmpfiles
    # rules run before the volume mount and are shadowed by it).
    systemd.services.woodpecker-server = {
      after = lib.mkAfter [ "woodpecker-secrets-setup.service" ];
      requires = [ "woodpecker-secrets-setup.service" ];
      serviceConfig = {
        User = lib.mkForce "woodpecker";
        DynamicUser = lib.mkForce false;
        PrivateUsers = lib.mkForce false;
        StateDirectory = lib.mkForce "${cfg.dataDir}/server";
        WorkingDirectory = lib.mkForce "${cfg.dataDir}/server";
        # Absolute StateDirectory on the data volume is NOT auto-bound
        # writable under ProtectSystem=strict (only /var/lib defaults
        # are): without this the server starts but sqlite creation in
        # the state dir fails EROFS ("unable to open database file").
        ReadWritePaths = [ "${cfg.dataDir}/server" ];
      };
    };

    services.woodpecker-agents.agents.local = {
      enable = cfg.agent.enable;
      environment = {
        WOODPECKER_SERVER = "localhost:9000";
        WOODPECKER_BACKEND = "local";
        WOODPECKER_HOSTNAME = "devops";
        WOODPECKER_AGENT_CONFIG_FILE = "${cfg.dataDir}/agent/agent.conf";
        # Upstream agent healthcheck defaults to :3000 — Hydra's WebUI
        # port on this VM. Loopback-only on 3001 avoids the collision
        # (whoever binds first wins; the loser restart-loops).
        WOODPECKER_HEALTHCHECK_ADDR = "127.0.0.1:3001";
        HOME = "${cfg.dataDir}/agent";
      };
      environmentFile = [ "${secretsDir}/woodpecker-agent.env" ];
      path = [
        pkgs.git
        pkgs.woodpecker-plugin-git
        pkgs.bash
        pkgs.coreutils
        pkgs.nix
        pkgs.cachix
      ];
    };

    # Upstream agent sandboxing (DynamicUser + ProtectSystem=strict) does
    # not fit the local backend (host execution, nix daemon socket,
    # workspace on the data volume): run as a static system user instead.
    # Pipeline code is trusted own-repo code by construction here.
    systemd.services."woodpecker-agent-local" = lib.mkIf cfg.agent.enable {
      after = lib.mkAfter [ "woodpecker-secrets-setup.service" ];
      requires = [ "woodpecker-secrets-setup.service" ];
      serviceConfig = {
        User = lib.mkForce "woodpecker-agent";
        DynamicUser = lib.mkForce false;
        PrivateUsers = lib.mkForce false;
        ProtectSystem = lib.mkForce false;
        WorkingDirectory = "${cfg.dataDir}/agent";
      };
    };

    systemd.services.woodpecker-secrets-setup = {
      description = "Stage Woodpecker secrets from virtiofs share and assemble env files";
      before = [
        "woodpecker-server.service"
        "woodpecker-agent-local.service"
      ];
      requiredBy = [ "woodpecker-server.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        # Fix on-volume dir ownership (pre-existing dirs are root-owned;
        # tmpfiles above ran before the volume mount and was shadowed).
        install -d -o woodpecker -g woodpecker -m0750 ${cfg.dataDir}/server
        install -d -o woodpecker-agent -g woodpecker-agent -m0750 ${cfg.dataDir}/agent
        mkdir -p ${secretsDir}
        for f in woodpecker-agent-secret woodpecker-grpc-secret github-oauth-client-id github-oauth-client-secret; do
          install -D -o root -g root -m0400 "/run/secrets/devops/$f" "${secretsDir}/$f"
        done
        {
          printf 'WOODPECKER_AGENT_SECRET=%s\n' "$(cat ${secretsDir}/woodpecker-agent-secret)"
          printf 'WOODPECKER_GRPC_SECRET=%s\n' "$(cat ${secretsDir}/woodpecker-grpc-secret)"
          printf 'WOODPECKER_GITHUB_CLIENT=%s\n' "$(cat ${secretsDir}/github-oauth-client-id)"
          printf 'WOODPECKER_GITHUB_SECRET=%s\n' "$(cat ${secretsDir}/github-oauth-client-secret)"
        } > ${secretsDir}/woodpecker-server.env
        printf 'WOODPECKER_AGENT_SECRET=%s\n' "$(cat ${secretsDir}/woodpecker-agent-secret)" \
          > ${secretsDir}/woodpecker-agent.env
        chmod 0400 ${secretsDir}/woodpecker-server.env ${secretsDir}/woodpecker-agent.env
      '';
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0755 root root - -"
      "d ${cfg.dataDir}/server 0750 woodpecker woodpecker - -"
      "d ${cfg.dataDir}/agent 0750 woodpecker-agent woodpecker-agent - -"
    ];
  };
}
