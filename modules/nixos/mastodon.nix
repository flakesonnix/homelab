# Mastodon Glitch Edition (cuddles.jetzt) Pocket-ID OIDC credential and
# Caddy integration. The OIDC client secret stays in sops and is rendered
# into an env file that services.mastodon.extraEnvFiles consumes — never
# in the Nix store.
{ config, lib, ... }:
lib.mkIf config.services.mastodon.enable {

  sops.templates."mastodon/oidc-env" = {
    # Mastodon services drop to the `mastodon` user and read this env file
    # (/run/secrets/rendered/mastodon/oidc-env).
    owner = "mastodon";
    mode = "0400";
    content = "OIDC_CLIENT_SECRET=${config.sops.placeholder."mastodon/oidc-client-secret"}\n";
  };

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
