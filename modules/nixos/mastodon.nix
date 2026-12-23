# Mastodon Glitch Edition (cuddles.jetzt) Caddy integration.
# Pocket-ID OIDC retired 2026-12-23 (410 at id.helianthus.jetzt);
# the instance uses local password login only (see services.nix).
{ config, lib, ... }:
lib.mkIf config.services.mastodon.enable {

  services.caddy.virtualHosts."http://${config.services.mastodon.localDomain}".extraConfig =
    lib.mkIf config.services.caddy.enable (
      lib.mkBefore ''
        # Rails does not serve public assets in production.
        root * ${config.services.mastodon.package}/public
        @static file
        handle @static {
          file_server {
            precompressed br gzip
          }
        }
      ''
    );

  # Reloading Caddy cannot pick up newly added group memberships.
  # A unit change forces a restart with access to Mastodon's media and socket.
  systemd.services.caddy.serviceConfig.SupplementaryGroups = lib.mkIf config.services.caddy.enable [
    "mastodon"
  ];
}
