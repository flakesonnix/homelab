{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.services.paperless;
in
{
  options.lucy.services.paperless = {
    enable = lib.mkEnableOption "Paperless-ngx document management";
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/data/paperless";
      description = "Paperless data directory (media, index, sqlite DB — kept on one volume).";
    };
    databaseName = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "paperless";
      description = "Database name (recorded for parity with the Postgres-backed services).";
    };
    databaseUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "paperless";
      description = "Database user (recorded for parity with the Postgres-backed services).";
    };
    databasePasswordSecret = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "database/paperless";
      description = "sops secret name for the database password (unused with the sqlite default).";
    };
  };

  config = lib.mkIf cfg.enable {
    services.paperless = {
      enable = true;
      inherit (cfg) dataDir;
      address = "0.0.0.0";
      # Use the cached package, which already includes German and English.
      tesseractLanguages = null;
      settings = {
        # Keep the database, index, originals and archives on the same volume.
        # No dependency on mireo's disabled PostgreSQL VM.
        PAPERLESS_DBENGINE = "sqlite";
        PAPERLESS_OCR_LANGUAGE = "deu+eng";
        PAPERLESS_TASK_WORKERS = 1;
        PAPERLESS_THREADS_PER_WORKER = 2;
      };
    };
    networking.firewall.allowedTCPPorts = [ config.services.paperless.port ];
  };
}
