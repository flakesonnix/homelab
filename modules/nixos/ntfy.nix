{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.ntfy;
in
{
  options.lucy.services.ntfy = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/ntfy";
    };
    adminTokenSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "ntfy/admin-token";
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 80 ];
    services.ntfy-sh = {
      enable = true;
      settings = {
        base-url = "http://ntfy.home.arpa";
        listen-http = "0.0.0.0:80";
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
