# Browser entry points. DNS (both resolvers) sends these names to Caddy,
# never straight to guests. The `gateway` set is SSO-protected via Pocket ID
# (oauth2-proxy, modules/nixos/sso.nix); protocol/API endpoints keep their
# own tokens. `native` hosts terminate TLS on mireo and use native auth.
let
  ips = import ../../hosts/mireo/vm-ips.nix;
in
{
  gateway = {
    "wiki.home.arpa".upstream = "http://${ips.wiki}:8080";
    "paperless.home.arpa".upstream = "http://${ips.paperless}:28981";
    "prowlarr.home.arpa".upstream = "http://${ips.nixarr}:9696";
    "sonarr.home.arpa".upstream = "http://${ips.nixarr}:8989";
    "radarr.home.arpa".upstream = "http://${ips.nixarr}:7878";
    "bazarr.home.arpa".upstream = "http://${ips.nixarr}:6767";
    "qbittorrent.home.arpa".upstream = "http://${ips.nixarr}:5252";
    "prometheus.home.arpa".upstream = "http://${ips.grafana}:9090";
    "adguard.home.arpa".upstream = "http://${ips.dns}:3000";
    "dash.home.arpa".upstream = "http://${ips.dash}:8082";
    "start.home.arpa".upstream = "http://${ips.dash}:8082";
    # Self-service: every SSO user may switch their OWN device only
    # (lan-vpn.py resolves MAC from the client IP); admins see/control all.
    "vpn.home.arpa" = {
      upstream = "unix//run/lan-vpn.sock";
      allowedGroups = [
        "admins"
        "users"
      ];
    };
    "iventoy.home.arpa" = {
      upstream = "http://127.0.0.1:26000";
      allowedGroups = [ "admins" ];
    };
    "music.home.arpa" = {
      upstream = "http://${ips.musicbox}:8095";
      loginBypassNetworks = [
        "127.0.0.1"
        "::1"
        "10.8.0.0/24"
        "fd00:cafe:1::/64"
      ];
    };
    "uptime-kuma.home.arpa" = {
      upstream = "http://${ips.uptime-kuma}:3001";
      publicPaths = [
        "/status/*"
        "/api/badge/*"
        "/api/status-page/*"
        "/assets/*"
        "/icon.svg"
        "/manifest.json"
      ];
    };
    "jellyfin.home.arpa".upstream = "http://127.0.0.1:8096";
    "media.home.arpa".upstream = "http://127.0.0.1:8096";
    "hydra.home.arpa".upstream = "http://${ips.woodpecker}:3000";
    # LDAP login (Pocket ID) in front; nanobot's own token still guards
    # the websocket channel behind it.
    "nanobot.home.arpa".upstream = "http://${ips.nanobot}:8765";
  };
  native = {
    "grafana.home.arpa".upstream = "http://${ips.grafana}:3000";
    # LLDAP UI only; the directory itself (3890/6360) is for smolkitten SSSD.
    "lldap.home.arpa".upstream = "http://${ips.lldap}:17170";
  };
}
