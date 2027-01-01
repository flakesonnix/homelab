{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.services.ntfy;
in
{
  options.lucy.services.ntfy = {
    enable = lib.mkEnableOption "ntfy push notification server";
    port = lib.mkOption {
      type = lib.types.port;
      default = 80;
      description = "Port ntfy listens on (firewall opens the same port).";
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/ntfy";
      description = "Directory holding ntfy's cache/auth/attachment databases.";
    };
    adminTokenSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "ntfy/admin-token";
      description = "sops secret name carrying the ntfy admin token.";
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ cfg.port ];
    services.ntfy-sh = {
      enable = true;
      settings = {
        base-url = "http://ntfy.home.arpa";
        listen-http = "0.0.0.0:${toString cfg.port}";
        cache-file = "${cfg.dataDir}/cache.db";
        auth-file = "${cfg.dataDir}/users.db";
        attachment-cache-dir = "${cfg.dataDir}/attachments";
      };
    };
    users.users.ntfy = {
      isSystemUser = true;
      group = "ntfy";
    };
    users.groups.ntfy = { };
    systemd.services.ntfy-sh = {
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        User = "ntfy";
        Group = "ntfy";
        ReadWritePaths = [ cfg.dataDir ];
      };
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 ntfy ntfy - -"
    ];
  };
}
