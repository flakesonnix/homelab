{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.immich;
  immich = config.services.immich;
in
{
  config = lib.mkIf cfg.enable {
    services.immich = {
      enable = true;
      host = "";
      mediaLocation = "${cfg.dataDir}/media";
      database = {
        name = cfg.databaseName;
        user = cfg.databaseUser;
      };
      settings = {
        server.externalDomain = "https://immich.home.arpa";
        passwordLogin.enabled = true;
        oauth.enabled = false;
      };
      machine-learning.environment = {
        MACHINE_LEARNING_CACHE_FOLDER = lib.mkForce "${cfg.dataDir}/cache";
        XDG_CACHE_HOME = lib.mkForce "${cfg.dataDir}/cache";
      };
    };

    # Keep every mutable component on the guest volume, not its tmpfs root.
    # PostgreSQL uses peer authentication; no shared DB or password is needed.
    services.postgresql = {
      package = pkgs.postgresql_17;
      dataDir = "${cfg.dataDir}/postgres";
      enableTCPIP = false;
    };
    services.redis.servers.immich = {
      appendOnly = true;
      settings.dir = lib.mkForce "${cfg.dataDir}/redis";
    };
    systemd.services = {
      immich-server = {
        requires = [ "redis-immich.service" ];
        after = [ "redis-immich.service" ];
        unitConfig.RequiresMountsFor = [ cfg.dataDir ];
      };
      immich-machine-learning = lib.mkIf immich.machine-learning.enable {
        unitConfig.RequiresMountsFor = [ cfg.dataDir ];
      };
      redis-immich = {
        unitConfig.RequiresMountsFor = [ cfg.dataDir ];
        serviceConfig.ReadWritePaths = [ "${cfg.dataDir}/redis" ];
      };
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0755 root root - -"
      "d ${immich.mediaLocation} 0700 ${immich.user} ${immich.group} - -"
      "d ${cfg.dataDir}/postgres 0700 postgres postgres - -"
      "d ${cfg.dataDir}/redis 0700 redis-immich redis-immich - -"
      "d ${cfg.dataDir}/cache 0700 ${immich.user} ${immich.group} - -"
    ];
  };
}
