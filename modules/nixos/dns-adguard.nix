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
