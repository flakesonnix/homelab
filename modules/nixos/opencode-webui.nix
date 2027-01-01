# opencode-webui: browser frontend for the local OpenCode service.
# Shows all coding sessions of the shared background service running
# on this host (the one the TUI attaches to) and lets other homelab
# devices continue prompting into a specific session. The backend
# (pkgs/opencode-webui) is a stdlib-only Python proxy: it discovers
# the loopback service via `opencode service status`, authenticates
# with the password from ~/.config/opencode/service.json, and guards
# every /api/* route with its own token (~/.config/opencode-webui/token,
# auto-generated 0600 on first start, or OPENCODE_WEBUI_TOKEN).
#
# Prompting a coding agent is effectively remote code execution, so
# the token is mandatory - there is no unauthenticated mode.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.opencode-webui;
in
{
  options.lucy.services.opencode-webui = {
    enable = lib.mkEnableOption "opencode-webui (OpenCode session WebUI for homelab devices)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/opencode-webui { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/opencode-webui { }";
      description = "The opencode-webui package.";
    };

    listen = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0";
      description = "Listen address. 0.0.0.0 = all interfaces (LAN/WG/Tailscale reach the UI; access is token-gated).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 4097;
      description = "TCP port of the webui.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "lucy";
      description = ''
        User running the service. Must own the OpenCode config
        (~/.config/opencode/service.json) so the backend can
        authenticate against the shared background service.
      '';
    };

    tokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Webui token file. Null = app default
        (~/.config/opencode-webui/token under the service user's home,
        auto-generated 0600 on first start).
      '';
    };

    opencodeBin = lib.mkOption {
      type = lib.types.path;
      default = "${pkgs.opencode}/bin/opencode";
      defaultText = lib.literalExpression ''"\${pkgs.opencode}/bin/opencode"'';
      description = "opencode binary used for service discovery (`opencode service status`).";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open the webui port in the firewall (allowedTCPPorts).";
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = lib.optional cfg.openFirewall cfg.port;

    systemd.services.opencode-webui = {
      description = "opencode-webui: OpenCode session WebUI (remote prompting)";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Home = config.users.users.${cfg.user}.home;
        WorkingDirectory = config.users.users.${cfg.user}.home;
        ExecStart =
          "${cfg.package}/bin/opencode-webui"
          + " --listen ${cfg.listen} --port ${toString cfg.port}"
          + " --opencode-bin ${cfg.opencodeBin}"
          + lib.optionalString (cfg.tokenFile != null) " --token-file ${cfg.tokenFile}";
        Restart = "on-failure";
        RestartSec = 3;
        UMask = "0077";
        NoNewPrivileges = true;
        LockPersonality = true;
        PrivateTmp = true;
        # ProtectHome stays off: the service must read the user's
        # ~/.config/opencode/service.json (upstream password) and the
        # webui token file under the same home.
        ProtectHome = false;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      };
    };
  };
}
