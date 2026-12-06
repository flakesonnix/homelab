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
      LoadCredential = [ "netbox-token:/run/secrets/management/netbox-api-token" ];
      ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/netbox-dhcp-sync.py} --lease-file /var/lib/dnsmasq/dnsmasq.leases --static-file ${staticAddresses} --dns-file ${dnsRecords} --url http://10.8.0.15:8000 --host netbox.home.arpa --token-file %d/netbox-token";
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
