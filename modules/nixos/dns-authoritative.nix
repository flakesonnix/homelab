# Knot authoritative-only primary (lucy.services.authdns).
# Serves the public zones listed in `zones`; zone files are installed by
# the caller at /etc/knot/zones/<domain>.zone (environment.etc) and copied
# to the writable state dir before knotd starts (journal lives next to
# the zone file). Secondaries (hosts/gelbetasse/knot.conf on the VPS)
# AXFR over Tailscale and serve publicly if mireo is down — SOA expire
# in the zone files bounds that fallback window.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.authdns;
  remoteId = i: "sec${toString i}";
in
{
  options.lucy.services.authdns = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    zones = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = [ ];
      description = "Domains served authoritatively; zone file per domain at /etc/knot/zones/<domain>.zone.";
    };
    secondaries = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = [ ];
      description = "Secondary addresses (IP@port or IP) allowed to AXFR and notified on changes.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.knot.enable = true;
    services.knot.settings = {
      server.listen = [
        "0.0.0.0@53"
        "::@53"
      ];
      acl = lib.optional (cfg.secondaries != [ ]) {
        id = "secondaries";
        address = map (s: lib.head (lib.splitString "@" s)) cfg.secondaries;
        action = "transfer";
      };
      remote = lib.imap0 (i: s: {
        id = remoteId i;
        address = s;
      }) cfg.secondaries;
      zone = map (
        z:
        {
          domain = z;
          file = "/var/lib/knot/zones/${z}.zone";
        }
        // lib.optionalAttrs (cfg.secondaries != [ ]) {
          notify = map remoteId (lib.range 0 (lib.length cfg.secondaries - 1));
        }
      ) cfg.zones;
    };

    # Zone files ship read-only via environment.etc; knotd needs a
    # writable copy for its journal.
    systemd.tmpfiles.rules = [
      "d /var/lib/knot/zones 0755 knot knot - -"
    ];
    systemd.services.knot.serviceConfig.ExecStartPre = [
      "${pkgs.coreutils}/bin/install -m 0644 /etc/knot/zones/*.zone /var/lib/knot/zones/"
    ];

    networking.firewall.allowedTCPPorts = [ 53 ];
    networking.firewall.allowedUDPPorts = [ 53 ];
  };
}
