{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.reverseProxy;
in
{
  options.lucy.services.reverseProxy = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    domain = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "home.arpa";
    };
    publicDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
    internalDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
    tlsEmail = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
    };
  };

  config = lib.mkIf cfg.enable {
    services.caddy.enable = true;
    networking.firewall.allowedTCPPorts = [
      80
      443
    ];
    systemd.tmpfiles.rules = [
      "d /var/lib/caddy 0750 caddy caddy - -"
    ];
  };
}
