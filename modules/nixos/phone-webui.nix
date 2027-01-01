/*
  phone-webui: schicke Telefonanlagen-WebUI + WebSIP (scripts/phone.py)

  Loopback only (127.0.0.1:8912): Caddy + ldap-guard in front
  (https://phone.home.arpa, mireo settings.nix — the /ws websocket
  upgrade is proxied straight to Asterisk's loopback HTTP server,
  without ldap-guard, because SIP digest auth protects it).

  The UI shows live Asterisk state (endpoints, trunk registrations,
  channels) via the Asterisk CLI, lists the fax inbox/outbox/queued
  spools (download + PDF upload for the fax-poller), tails the CDR
  CSV, and embeds a JsSIP softphone (WebSIP) whose SIP password is
  entered in the browser and never touches this server.

  Runs as the asterisk user: the CLI control socket and the fax
  spool are asterisk-owned. Requires services.asteriskLocal (soft
  dependency like services.voip, guarded via `options`).
*/
{
  config,
  lib,
  pkgs,
  options,
  ...
}:
let
  cfg = config.services.phoneWebui;

  hasAsterisk = options.services ? asteriskLocal;
  asteriskCfg = config.services.asteriskLocal or { };

  # Fax spool dirs follow the asteriskLocal fax config; explicit
  # phoneWebui options win. Null (fax disabled) falls back to the
  # on-rootfs defaults the mireo host uses while /data is offline.
  defaultInbox = "/var/lib/asterisk/fax/inbox";
  defaultOutbox = "/var/lib/asterisk/fax/outbox";
  defaultQueued = "/var/lib/asterisk/fax/queued";

  inboxDir =
    if cfg.faxInboxDir != null then
      cfg.faxInboxDir
    else if hasAsterisk && (asteriskCfg.fax.inboxDir or null) != null then
      asteriskCfg.fax.inboxDir
    else
      defaultInbox;
  outboxDir =
    if cfg.faxOutboxDir != null then
      cfg.faxOutboxDir
    else if hasAsterisk && (asteriskCfg.faxSend.outboxDir or null) != null then
      asteriskCfg.faxSend.outboxDir
    else
      defaultOutbox;
  queuedDir =
    if cfg.faxQueuedDir != null then
      cfg.faxQueuedDir
    else if hasAsterisk && (asteriskCfg.faxSend.queuedDir or null) != null then
      asteriskCfg.faxSend.queuedDir
    else
      defaultQueued;

  phones = if hasAsterisk then asteriskCfg.phones or { } else { };
  extensionsJson = pkgs.writeText "phone-extensions.json" (
    builtins.toJSON (
      lib.mapAttrsToList (name: phone: {
        inherit name;
        inherit (phone) extension webRtc;
      }) phones
    )
  );

  jssip = pkgs.callPackage ../../pkgs/jssip { };

  wsUrlValue = if cfg.wsUrl != null then cfg.wsUrl else "wss://${cfg.sipHost}/ws";
in
{
  options.services.phoneWebui = {
    enable = lib.mkEnableOption "phone system WebUI + WebSIP softphone (loopback, Caddy/ldap-guard in front)";

    listen = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Bind address. Loopback-only by design (Caddy terminates LAN access).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8912;
      description = "Loopback HTTP port (Caddy reverse-proxies here).";
    };

    sipHost = lib.mkOption {
      type = lib.types.str;
      default = "phone.home.arpa";
      description = "SIP domain the WebSIP client registers against (browser-readable host).";
    };

    wsUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "wss://phone.home.arpa/ws";
      description = "WebSocket URL for JsSIP. Null = wss://<sipHost>/ws (Caddy TLS + /ws proxy to Asterisk).";
    };

    faxInboxDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Fax inbox spool (read). Null = services.asteriskLocal.fax.inboxDir, else /var/lib/asterisk/fax/inbox.";
    };

    faxOutboxDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Fax outbox spool (PDF uploads land here for the fax-poller). Null = asteriskLocal.faxSend.outboxDir, else /var/lib/asterisk/fax/outbox.";
    };

    faxQueuedDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Fax queued spool (read). Null = asteriskLocal.faxSend.queuedDir, else /var/lib/asterisk/fax/queued.";
    };

    cdrFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/log/asterisk/cdr-csv/Master.csv";
      description = "Asterisk CDR CSV (Anruflog tab). Missing file renders as an empty log.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = hasAsterisk;
        message = "services.phoneWebui needs modules/nixos/asterisk.nix in the host imports (provides services.asteriskLocal, the asterisk user and the CLI socket).";
      }
      {
        assertion = !hasAsterisk || asteriskCfg.enable;
        message = "services.phoneWebui needs services.asteriskLocal.enable = true (it drives the Asterisk CLI as the asterisk user).";
      }
      {
        assertion = cfg.listen == "127.0.0.1" || cfg.listen == "::1";
        message = "services.phoneWebui: listen must stay loopback (Caddy + ldap-guard terminate LAN access).";
      }
      {
        assertion = lib.all (d: lib.hasPrefix "/" d) [
          inboxDir
          outboxDir
          queuedDir
        ];
        message = "services.phoneWebui: fax dirs must be absolute runtime paths.";
      }
    ];

    systemd.services.phone-webui = {
      description = "phone-webui: PBX dashboard, WebSIP softphone and fax spool UI";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "asterisk.service"
      ];
      wants = [ "network-online.target" ];

      serviceConfig = {
        Type = "simple";
        User = "asterisk";
        Group = "asterisk";
        ExecStart = ''
          ${pkgs.python3}/bin/python3 ${../../scripts/phone.py} \
            --listen ${cfg.listen} --port ${toString cfg.port} \
            --asterisk-bin ${config.services.asterisk.package}/bin/asterisk \
            --extensions-json ${extensionsJson} \
            --jssip-js ${jssip}/share/jssip/jssip.min.js \
            --sip-host ${cfg.sipHost} \
            --ws-url ${wsUrlValue} \
            --cdr-file ${cfg.cdrFile} \
            --fax-inbox ${inboxDir} \
            --fax-outbox ${outboxDir} \
            --fax-queued ${queuedDir}'';
        Restart = "on-failure";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        # Uploads write the outbox only; inbox/queued/CDR are read-only
        # views (strict mode still allows reading them).
        ReadWritePaths = [ outboxDir ];
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      };
    };
  };
}
