{
  config,
  lib,
  pkgs,
  ...
}:
let
  inventory = import ../../data/network/devices.nix { inherit lib; };
  staticAddresses = pkgs.writeText "netbox-static-addresses.json" (
    builtins.toJSON (map (record: record.ip) (lib.attrValues inventory.addresses))
  );
  dnsRecords = pkgs.writeText "netbox-dnsmasq-host-records.json" (
    builtins.toJSON config.services.dnsmasq.settings.host-record
  );
  netboxUrl = "http://${(import ./vm-ips.nix).netbox}:8000";
  netboxHost = "netbox.home.arpa";
  waitForNetBox = pkgs.writeShellScript "netbox-dhcp-sync-ready" ''
    status=0
    code=$(${pkgs.curl}/bin/curl --noproxy '*' --silent --show-error --max-time 4 \
      --output /dev/null --write-out '%{http_code}' \
      --header 'Host: ${netboxHost}' '${netboxUrl}/login/') || status=$?
    case "$status:$code" in
      0:2??|0:3??) exit 0 ;;
      7:*|28:*|52:*|55:*|56:*|0:502|0:503|0:504)
        echo "NetBox is not ready; deferring DHCP sync to the next timer run."
        exit 1
        ;;
      *)
        echo "NetBox readiness check failed (curl $status, HTTP $code)." >&2
        exit 255
        ;;
    esac
  '';
in
{
  # dnsmasq owns this host-side file; the management guest cannot read it.
  systemd.services.netbox-dhcp-sync = {
    description = "Synchronize active dnsmasq DHCP leases to NetBox";
    after = [
      "dnsmasq.service"
      "microvm@management.service"
    ];
    requires = [ "dnsmasq.service" ];
    serviceConfig = {
      Type = "oneshot";
      # Starting QEMU is not application readiness. An unavailable guest
      # skips this run instead of failing a switch that restarts the sync.
      ExecCondition = waitForNetBox;
      LoadCredential = [ "netbox-token:/run/secrets/management/netbox-api-token" ];
      ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/netbox-dhcp-sync.py} --lease-file /var/lib/dnsmasq/dnsmasq.leases --static-file ${staticAddresses} --dns-file ${dnsRecords} --url ${netboxUrl} --host ${netboxHost} --token-file %d/netbox-token";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
  systemd.timers.netbox-dhcp-sync = {
    description = "Refresh NetBox DHCP leases every minute";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitInactiveSec = "1min";
      AccuracySec = "1s";
    };
  };
}
