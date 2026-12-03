{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.librenms;
  domain = if config.networking.domain == null then "home.arpa" else config.networking.domain;
in
{
  # The LibreNMS web/poller stack comes from nixpkgs' services.librenms
  # module in the management microVM; this module only syncs Nix devices.
  config = lib.mkIf cfg.enable {
    systemd.services.librenms-reconcile = {
      description = "Reconcile LibreNMS devices from Nix data (idempotent)";
      # Upstream has no librenms.service: wait for setup + the web server.
      after = [
        "librenms-setup.service"
        "nginx.service"
      ];
      requires = [
        "librenms-setup.service"
        "nginx.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      environment.LIBRENMS_API_KEY_FILE = "/run/secrets/management/librenms-api-key";
      path = with pkgs; [
        curl
        jq
      ];
      script = ''
        set -eu
        key=$(cat "$LIBRENMS_API_KEY_FILE")
        addresses='${
          builtins.toJSON (lib.attrValues (import ../../data/network/devices.nix { inherit lib; }).addresses)
        }'
        echo "$addresses" | jq -c '.[]' | while read -r record; do
          # Add by IP: no dependency on DNS from inside the guest.
          ip=$(jq -r '.ip' <<<"$record")
          curl -sf -X POST "http://librenms.${domain}/api/v0/devices" \
            -H "X-Auth-Token: $key" \
            -H "Content-Type: application/json" \
            -d "{\"hostname\": \"$ip\"}" || true
        done
      '';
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
