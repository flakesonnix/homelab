{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.netbox;
in
{
  # The NetBox service itself comes from nixpkgs' services.netbox module in
  # the management microVM; this module only keeps the Nix -> NetBox sync.
  config = lib.mkIf cfg.enable {
    systemd.services.netbox-reconcile = {
      description = "Reconcile NetBox IPAM addresses from Nix data (idempotent)";
      after = [ "netbox.service" ];
      requires = [ "netbox.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      # Loopback avoids guest DNS; Host must still match ALLOWED_HOSTS.
      environment.NETBOX_URL = "http://127.0.0.1:8000";
      # Per-VM secrets dir (least privilege); key: management/netbox-api-token.
      environment.NETBOX_TOKEN_FILE = "/run/secrets/management/netbox-api-token";
      path = with pkgs; [
        curl
        jq
      ];
      script = ''
        set -euo pipefail
        # netbox.service is considered started before gunicorn listens.
        # Retry connection failures without hiding authentication/API errors.
        curl -sS --retry 30 --retry-connrefused --retry-delay 2 \
          --retry-max-time 120 --max-time 5 -o /dev/null \
          -H "Host: netbox.home.arpa" "$NETBOX_URL/api/"
        token=$(cat "$NETBOX_TOKEN_FILE")
        addresses='${
          builtins.toJSON (lib.attrValues (import ../../data/network/devices.nix { inherit lib; }).addresses)
        }'
        echo "$addresses" | jq -c '.[]' | while read -r record; do
          address=$(jq -r '.address' <<<"$record")
          dnsName=$(jq -r '.dns_name' <<<"$record")
          # Idempotent: patch an existing IPAM entry instead of creating
          # duplicates on every run (Nix state wins for the DNS name).
          id=$(curl -sf -G "$NETBOX_URL/api/ipam/ip-addresses/" \
            -H "Host: netbox.home.arpa" \
            -H "Authorization: Bearer $token" \
            --data-urlencode "address=$address" | jq -r '.results[0].id // empty')
          if [ -n "$id" ]; then
            curl -sf -X PATCH "$NETBOX_URL/api/ipam/ip-addresses/$id/" \
              -H "Host: netbox.home.arpa" \
              -H "Authorization: Bearer $token" \
              -H "Content-Type: application/json" \
              -d "{\"dns_name\":\"$dnsName\"}"
          else
            curl -sf -X POST "$NETBOX_URL/api/ipam/ip-addresses/" \
              -H "Host: netbox.home.arpa" \
              -H "Authorization: Bearer $token" \
              -H "Content-Type: application/json" \
              -d "{\"address\":\"$address\",\"dns_name\":\"$dnsName\",\"status\":\"active\"}"
          fi
        done
      '';
    };
    systemd.timers.netbox-reconcile = {
      description = "Daily NetBox inventory convergence";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
      };
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 netbox netbox - -"
    ];
  };
}
