{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.rustdesk;
in
{
  options.lucy.services.rustdesk = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/rustdesk";
    };
  };

  config = lib.mkIf cfg.enable {
    services.rustdesk-server = {
      enable = true;
      openFirewall = true;
      signal.relayHosts = lib.mkDefault [ "10.8.0.25" ];
    };
    systemd.services.rustdesk-signal = {
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        WorkingDirectory = lib.mkForce cfg.dataDir;
        ReadWritePaths = [ cfg.dataDir ];
      };
    };
    systemd.services.rustdesk-relay = {
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        WorkingDirectory = lib.mkForce cfg.dataDir;
        ReadWritePaths = [ cfg.dataDir ];
      };
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 rustdesk rustdesk - -"
    ];
  };
}
