{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.dns;
in
{
  options.lucy.services.dns = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    domain = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "home.arpa";
    };
    upstream = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "9.9.9.9" ];
    };
    blocklists = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
    forwardDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
  };

  config = lib.mkIf cfg.enable {
    services.adguardhome.enable = true;
    # DNS on 53 (TCP+UDP); the UI port is opened by the guest's
    # ldap-web-guard, not here. (443 was wrong: that is host Caddy.)
    # No tmpfiles rule: the unit's StateDirectory=AdGuardHome and the
    # mk-microvm volume rule create /var/lib/AdGuardHome.
    networking.firewall.allowedTCPPorts = [ 53 ];
    networking.firewall.allowedUDPPorts = [ 53 ];
  };
}
