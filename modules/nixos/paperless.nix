{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.services.paperless;
in
{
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
