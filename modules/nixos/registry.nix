{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.registry;
in
{
  options.lucy.services.registry = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/registry";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 5000;
    };
  };

  config = lib.mkIf cfg.enable {
    services.dockerRegistry = {
      enable = true;
      listenAddress = "0.0.0.0";
      inherit (cfg) port;
      storagePath = cfg.dataDir;
      openFirewall = true;
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 docker-registry docker-registry - -"
    ];
  };
}
