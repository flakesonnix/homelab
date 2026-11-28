{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.netbox;
  domain = if config.networking.domain == null then "home.arpa" else config.networking.domain;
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
      # Caddy serves plain HTTP on the LAN (no public CA for .home.arpa).
      environment.NETBOX_URL = "http://netbox.${domain}";
      # Per-VM secrets dir (least privilege); key: management/netbox-api-token.
      environment.NETBOX_TOKEN_FILE = "/run/secrets/management/netbox-api-token";
      path = with pkgs; [
        curl
        jq
      ];
      script = ''
        set -eu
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
            -H "Authorization: Token $token" \
            --data-urlencode "address=$address" | jq -r '.results[0].id // empty')
          if [ -n "$id" ]; then
            curl -sf -X PATCH "$NETBOX_URL/api/ipam/ip-addresses/$id/" \
              -H "Authorization: Token $token" \
              -H "Content-Type: application/json" \
              -d "{\"dns_name\":\"$dnsName\"}" || true
          else
            curl -sf -X POST "$NETBOX_URL/api/ipam/ip-addresses/" \
              -H "Authorization: Token $token" \
              -H "Content-Type: application/json" \
              -d "{\"address\":\"$address\",\"dns_name\":\"$dnsName\",\"status\":\"active\"}" || true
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
