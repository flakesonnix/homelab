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
    enable = lib.mkEnableOption "RustDesk relay/signal server";
    relayHost = lib.mkOption {
      type = lib.types.str;
      default = "10.8.0.25";
      description = "Default relay host handed to clients (hosts may override services.rustdesk-server.signal.relayHosts).";
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/rustdesk";
      description = "Working directory for the rustdesk signal/relay services.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.rustdesk-server = {
      enable = true;
      openFirewall = true;
      signal.relayHosts = lib.mkDefault [ cfg.relayHost ];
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
