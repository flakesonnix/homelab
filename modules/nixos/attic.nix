{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.attic;
in
{
  options.lucy.services.attic = {
    enable = lib.mkEnableOption "Attic binary cache server";
    port = lib.mkOption {
      type = lib.types.port;
      default = 80;
      description = "Port atticd listens on (firewall opens the same port).";
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/attic";
      description = "Directory holding atticd's database and stored cache objects.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.atticd = {
      enable = true;
      user = "attic";
      group = "attic";
      environmentFile = "/run/attic-secrets/server.env";
      settings = {
        listen = "0.0.0.0:${toString cfg.port}";
        database.url = "sqlite://${cfg.dataDir}/server.db?mode=rwc";
        storage = {
          type = "local";
          path = "${cfg.dataDir}/storage";
        };
      };
    };
    networking.firewall.allowedTCPPorts = [ cfg.port ];
    users.users.attic = {
      isSystemUser = true;
      group = "attic";
    };
    users.groups.attic = { };
    systemd.services.atticd.serviceConfig = {
      DynamicUser = lib.mkForce false;
      # Port 80 needs the capability in the VM's network user namespace.
      PrivateUsers = lib.mkForce false;
      ReadWritePaths = [ cfg.dataDir ];
      AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
      CapabilityBoundingSet = lib.mkForce [ "CAP_NET_BIND_SERVICE" ];
    };
    systemd.services.attic-secrets-setup = {
      description = "Stage Attic secrets from virtiofs share";
      before = [ "atticd.service" ];
      requiredBy = [ "atticd.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        RuntimeDirectory = "attic-secrets";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
      };
      script = ''
        set -eu
        # Preserve the existing signing key. Translate its legacy variable name
        # in private tmpfs rather than writing back into the read-only share.
        sed 's/^ATTIC_SERVER_TOKEN_RS256_SECRET=/ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=/' \
          /run/secrets/artifacts/attic-env > /run/attic-secrets/server.env
      '';
    };
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 attic attic - -"
    ];
  };
}
