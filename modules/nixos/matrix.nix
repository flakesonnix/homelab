{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.services.matrix;
in
{
  config = lib.mkIf cfg.enable {
    # Keep PostgreSQL in this guest: the dedicated database VM is retired.
    # Unix-socket peer auth needs neither a password nor a public database port.
    services.postgresql = {
      enable = true;
      # Synapse refuses databases with the system's usual en_US.UTF-8 collation.
      initdbArgs = [
        "--encoding=UTF8"
        "--locale=C"
      ];
      ensureDatabases = [ cfg.databaseName ];
      ensureUsers = [
        {
          name = cfg.databaseUser;
          ensureDBOwnership = true;
        }
      ];
      authentication = lib.mkBefore ''
        local ${cfg.databaseName} ${cfg.databaseUser} peer map=matrix-synapse
      '';
      identMap = ''
        matrix-synapse matrix-synapse ${cfg.databaseUser}
      '';
    };
    services.matrix-synapse = {
      enable = true;
      dataDir = cfg.dataDir;
      settings = {
        server_name = cfg.serverName;
        public_baseurl = "https://${cfg.serverName}/";
        enable_registration = false;
        report_stats = false;
        database = {
          name = "psycopg2";
          args = {
            database = cfg.databaseName;
            user = cfg.databaseUser;
          };
        };
        listeners = [
          {
            port = 8008;
            bind_addresses = [ "0.0.0.0" ];
            type = "http";
            tls = false;
            x_forwarded = true;
            resources = [
              {
                names = [
                  "client"
                  "federation"
                ];
                compress = false;
              }
            ];
          }
        ];
      };
    };
    # Public TLS and federation on :443 terminate on the VPS, not the guest.
    networking.firewall.allowedTCPPorts = [ 8008 ];
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 matrix-synapse matrix-synapse - -"
    ];
  };
}
