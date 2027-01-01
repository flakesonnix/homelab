{
  pkgs,
  lib,
  self,
  nixhearth,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; })
    nixosEval
    forceB
    sopsStub
    ;

  # ---- epg-refresh unit tests (must never block switch/rollback) ----
  epgEnabled = nixosEval [
    sopsStub
    nixhearth.nixosModules.epg-refresh
    {
      services.epg-refresh = {
        enable = true;
        apiTokenFile = "/run/secrets/jellyfin/epg-api-token";
        # Required (non-defaulted) values, as a consumer would set them.
        user = "lucy";
        epgHost = "mireo.home.arpa";
        remoteUser = "root";
        jellyfinUrl = "http://jellyfin.home.arpa:8096";
        m3uPaths = "/data/Jellyfin/TV/tvsd.m3u /data/Jellyfin/TV/tvhd.m3u";
      };
    }
  ];
  checkEpg =
    forceB (
      epgEnabled.systemd.services.epg-refresh.wantedBy == [ ]
    ) "epg: never wanted by multi-user (timer-driven only)"
    && forceB (
      epgEnabled.systemd.timers.epg-refresh.timerConfig.OnCalendar == "daily"
    ) "epg: daily convergence timer"
    && forceB (
      epgEnabled.services.epg-refresh.epgHost == "mireo.home.arpa"
    ) "epg: jellyfin host is mireo (host service, no microVM)"
    && forceB (lib.hasInfix "/data/Jellyfin/TV/tvsd.m3u" epgEnabled.services.epg-refresh.m3uPaths) "epg: m3us under the host library path";
in
{
  inherit epgEnabled checkEpg;
}
