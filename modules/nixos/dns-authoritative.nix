# Knot authoritative-only primary (lucy.services.authdns).
# Zones are declared as record data in `zones` (see
# hosts/mireo/authdns-zones.nix); this module renders the zone files to
# /etc/knot/zones/<domain>.zone (environment.etc) and copies them to the
# writable state dir before knotd starts (journal lives next to the zone
# file). Secondaries (hosts/gelbetasse/knot.conf on the VPS) AXFR over
# Tailscale and serve publicly if mireo is down — the SOA expire below
# bounds that fallback window. Bump `serial` when records change.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.authdns;
  remoteId = i: "sec${toString i}";

  zoneType = lib.types.submodule {
    options = {
      domain = lib.mkOption {
        type = lib.types.nonEmptyStr;
        description = "Zone name, e.g. \"bici.casa\".";
      };
      ttl = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3600;
      };
      serial = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2026123101;
        description = "SOA serial — bump on record changes.";
      };
      refresh = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10800;
      };
      retry = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3600;
      };
      expire = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2592000;
        description = "SOA expire in seconds (30d fallback window for secondaries).";
      };
      minimum = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3600;
      };
      nameservers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [
          "ns1.gelbetasse.org."
          "ns2.gelbetasse.org."
        ];
      };
      records = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Zone-file RR lines under the zone $ORIGIN, e.g. \"@ IN A 203.0.113.1\". SOA/NS are generated from the options above.";
      };
    };
  };

  zoneText = z: ''
    $ORIGIN ${z.domain}.
    $TTL ${toString z.ttl}
    @ IN SOA ns1.gelbetasse.org. hostmaster.gelbetasse.org. ${toString z.serial} ${toString z.refresh} ${toString z.retry} ${toString z.expire} ${toString z.minimum}
    ${lib.concatMapStringsSep "\n" (ns: "@ IN NS ${ns}") z.nameservers}
    ${lib.concatStringsSep "\n" z.records}
  '';
in
{
  options.lucy.services.authdns = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    zones = lib.mkOption {
      type = lib.types.listOf zoneType;
      default = [ ];
      description = "Public zones served authoritatively; records are zone-file RR lines. A list (not an attrset keyed by domain) because the microvm host marshals guest `config` attrs and splits dotted keys.";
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
          domain = z.domain;
          file = "/var/lib/knot/zones/${z.domain}.zone";
        }
        // lib.optionalAttrs (cfg.secondaries != [ ]) {
          notify = map remoteId (lib.range 0 (lib.length cfg.secondaries - 1));
        }
      ) cfg.zones;
    };

    environment.etc = lib.listToAttrs (
      map (z: lib.nameValuePair "knot/zones/${z.domain}.zone" { text = zoneText z; }) cfg.zones
    );

    # Zone files ship read-only via environment.etc; knotd needs a
    # writable copy for its journal.
    systemd.tmpfiles.rules = [
      "d /var/lib/knot/zones 0755 knot knot - -"
    ];
    systemd.services.knot.serviceConfig.ExecStartPre = [
      "${pkgs.writeShellScript "knot-zones-install" ''
        mkdir -p /var/lib/knot/zones
        install -m 0644 /etc/knot/zones/*.zone /var/lib/knot/zones/
      ''}"
    ];

    # Knot binds 0.0.0.0@53 + ::@53; the guest's systemd-resolved stub
    # listeners (127.0.0.53/54) make that bind fail with EADDRINUSE
    # (same collision as on the Debian VPS). Stub off keeps upstream
    # resolution via the networkd DNS servers (microvm-base).
    services.resolved.settings.Resolve.DNSStubListener = "no";

    networking.firewall.allowedTCPPorts = [ 53 ];
    networking.firewall.allowedUDPPorts = [ 53 ];
  };
}
