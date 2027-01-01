# ap515-webui: custom WebUI for the Aruba AP515 (Instant), served
# loopback-only behind Caddy (same front-door pattern as netwatch).
# Standalone binary from pkgs/ap515-webui (fetchFromGitHub
# flakesonnix/ap515-webui): status/drift, SSID/RADIUS/ARM editor with
# Instant-CLI preview and one-click apply via swarm.cgi.
#
# Public instance on mireo runs in mock mode (no AP contact, no
# secrets) behind https://ap515.gelbetasse.org -- the gelbetasse VPS
# terminates TLS and proxies over Tailscale to the mireo Caddy vhost
# (hosts/gelbetasse/ap515.caddy). The declarative lucy.services.ap515
# module stays the source of truth for the real AP; this service is
# the interactive/demo counterpart.
#
# Secrets (real mode only) come from the optional environmentFile
# (AP515_ADMIN_PASSWORD, AP515_RADIUS_SECRET, AP515_PSK_<i>) and are
# never stored in the Nix store or the state dir (desired.json holds
# placeholders/flags only, see ADR-0002 in the ap515-webui repo).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.ap515webui;
in
{
  options.lucy.services.ap515webui = {
    enable = lib.mkEnableOption "ap515-webui (custom Aruba AP515 WebUI, loopback behind Caddy)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/ap515-webui { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/ap515-webui { }";
      description = "The ap515-webui binary package.";
    };

    listen = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:8915";
      description = "Listen address (loopback by default; Caddy+ldap-guard/VPS TLS in front).";
    };

    apUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://10.8.0.141:4343";
      description = "AP management URL (unused in mock mode).";
    };

    mock = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Mock/demo mode: in-memory AP, no AP contact, no secrets
        needed. The public mireo instance runs this way; set false
        (plus environmentFile with the AP secrets) for real applies.
      '';
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Optional environment file with AP515_ADMIN_PASSWORD /
        AP515_RADIUS_SECRET / AP515_PSK_<i> for real mode. Never put
        secret values in Nix; reference a root-only file (0600).
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.ap515-webui = {
      description = "ap515-webui: custom WebUI for Aruba AP515 (loopback, Caddy in front)";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        StateDirectory = "ap515-webui";
        WorkingDirectory = "/var/lib/ap515-webui";
        ExecStart =
          "${cfg.package}/bin/ap515-webui"
          + " -listen ${cfg.listen}"
          + " -ap-url ${cfg.apUrl}"
          + " -state-dir /var/lib/ap515-webui"
          + lib.optionalString cfg.mock " -mock";
        Restart = "on-failure";
        RestartSec = 2;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        LockPersonality = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        # No egress in mock demo mode; real mode only to the AP / its
        # LAN segment (management is HTTPS :4343 on the AP itself).
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ] ++ lib.optional (!cfg.mock) "10.8.0.0/24";
        UMask = "0077";
      }
      // lib.optionalAttrs (cfg.environmentFile != null) {
        EnvironmentFile = toString cfg.environmentFile;
      };
    };
  };
}
