{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.librenms;
in
{
  # The LibreNMS web/poller stack comes from nixpkgs' services.librenms
  # module in the management microVM; this module only syncs Nix devices.
  config = lib.mkIf cfg.enable {
    systemd.services.librenms-reconcile = {
      description = "Reconcile LibreNMS devices from Nix data (idempotent)";
      # LibreNMS uses Caddy and PHP-FPM in the management VM, not nginx.
      after = [
        "librenms-setup.service"
        "phpfpm-librenms.service"
        "caddy.service"
      ];
      requires = [
        "librenms-setup.service"
        "phpfpm-librenms.service"
        "caddy.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        LoadCredential = [ "librenms-token:/run/secrets/management/librenms-api-key" ];
        ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/librenms-reconcile.py} --devices /etc/librenms-managed-devices.json --token-file %d/librenms-token --url http://127.0.0.1 --host librenms.home.arpa";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
      };
    };
    systemd.timers.librenms-reconcile = {
      description = "Daily LibreNMS device convergence";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
      };
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 librenms librenms - -"
    ];
  };
}
