/*
  * tvheadend: DVB-C/DVB-S/DVB-T + IPTV streaming server with WebUI
  * (pkgs/tvheadend — vendored, tvheadend is gone from nixpkgs).
  *
  * On mireo the tuner is the FRITZ!Box 6660 Cable: its built-in SAT>IP
  * server (DVB-C, standard SAT>IP per AVM) is auto-discovered by
  * tvheadend via SSDP — no USB tuner, no FritzBox special-casing.
  * SAT>IP must be enabled on the box once (FRITZ!Box UI: Heimnetz →
  * SAT>IP-Server), then the tvheadend first-run wizard (https://
  * tv.home.arpa) creates the admin user, a DVB-C network over the
  * discovered SAT>IP tuner and runs the channel scan.
  *
  * Loopback only + LDAP login: HTTP (:9981) and HTSP (:9982) bind
  * 127.0.0.1 and are exposed via Caddy + ldap-guard (https://
  * tv.home.arpa, settings.nix) — the same front door as netwatch.
  * Tvheadend has no LDAP of its own, so its internal ACL is disabled
  * (--noacl): safe only because the loopback assertion below keeps
  * the backend unreachable except through the LDAP-guarded vhost
  * (netwatch's backend trusts the same boundary). The LLDAP users
  * (admins|users) are the only Tvheadend logins; internal tvheadend
  * accounts stay unused. Direct LAN/tailnet playback uses the
  * HLS/M3U streams through that vhost; HTSP clients (Kodi) would
  * need a non-loopback bindAddress (asserted against, by design).
  *
  * Shutdown quirk: upstream 4.3 double-frees on exit with current
  * glibc (SIGABRT after a clean config save). SuccessExitStatus
  * declares that abort a successful stop so restarts don't flap.
  *
  * Debugging: systemctl status tvheadend; journalctl -u tvheadend.
*/
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # lucy.services.*, not services.tvheadend: nixpkgs' rename.nix still
  # carries a removed-option stub for services.tvheadend, which blocks
  # redefining nested options under that prefix.
  cfg = config.lucy.services.tvheadend;
in
{
  options.lucy.services.tvheadend = {
    enable = lib.mkEnableOption "Tvheadend TV streaming server (WebUI, DVB-C via FritzBox SAT>IP)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/tvheadend { };
      description = "Tvheadend package. Defaults to the vendored pkgs/tvheadend (gone from nixpkgs).";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "tvheadend";
      description = "System user running tvheadend (created by this module).";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "tvheadend";
      description = "System group running tvheadend (created by this module).";
    };

    httpPort = lib.mkOption {
      type = lib.types.port;
      default = 9981;
      description = "HTTP/WebUI port (Caddy reverse-proxies https://tv.home.arpa here).";
    };

    htspPort = lib.mkOption {
      type = lib.types.port;
      default = 9982;
      description = "HTSP port (loopback; same bind as HTTP).";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Bind address for HTTP+HTSP. Loopback-only by design (Caddy in front).";
    };

    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/tvheadend";
      description = "Tvheadend configuration/state directory (-c).";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "--satip_xml http://192.168.178.1:49000/satip" ];
      description = "Extra tvheadend CLI args (e.g. explicit SAT>IP server XML if SSDP discovery misses the FritzBox).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.bindAddress == "127.0.0.1" || cfg.bindAddress == "::1";
        message = "lucy.services.tvheadend: bindAddress must stay loopback (Caddy terminates LAN access; HTSP stays host-local).";
      }
    ];

    users.users.${cfg.user} = {
      isSystemUser = true;
      inherit (cfg) group;
      home = cfg.configDir;
    };

    users.groups.${cfg.group} = { };

    systemd.services.tvheadend = {
      description = "Tvheadend TV streaming server (WebUI + DVB-C via FritzBox SAT>IP)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        ExecStart = ''
          ${cfg.package}/bin/tvheadend \
            -c ${cfg.configDir} \
            -u ${cfg.user} -g ${cfg.group} \
            --bindaddr ${cfg.bindAddress} \
            --noacl \
            --http_port ${toString cfg.httpPort} \
            --htsp_port ${toString cfg.htspPort} \
            ${lib.escapeShellArgs cfg.extraArgs}'';
        User = cfg.user;
        Group = cfg.group;
        StateDirectory = "tvheadend";
        StateDirectoryMode = "0750";
        Restart = "on-failure";
        RestartSec = 5;
        # Upstream 4.3 aborts (double-free) after saving config on exit;
        # treat SIGABRT as the clean stop it already completed.
        SuccessExitStatus = [ "SIGABRT" ];
        KillSignal = "SIGINT";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        # No PrivateDevices: a future USB DVB tuner must stay reachable.
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
          "AF_UNIX"
        ];
      };
    };
  };
}
