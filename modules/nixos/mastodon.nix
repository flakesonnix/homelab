# Mastodon Glitch Edition (cuddles.jetzt) LDAP credential and Caddy integration.
# The bind password stays in sops and is rendered into an env file that
# services.mastodon.extraEnvFiles consumes — never in the Nix store.
{ config, lib, ... }:
lib.mkIf config.services.mastodon.enable {
  sops.templates."mastodon/ldap-env" = {
    # Mastodon services drop to the `mastodon` user and read this env file.
    owner = "mastodon";
    mode = "0400";
    content = "LDAP_PASSWORD=${config.sops.placeholder."lldap/admin-password"}\n";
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
