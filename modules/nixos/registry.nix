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
    enable = lib.mkEnableOption "Docker/OCI registry";
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/registry";
      description = "Registry storage directory.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 5000;
      description = "Port the registry listens on (firewall opened by the upstream module).";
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
