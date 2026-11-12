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
