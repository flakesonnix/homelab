{
  lib,
  pkgs,
  wrappers,
  ...
}:
let
  clementineWrapped = wrappers.lib.wrapPackage {
    inherit pkgs;
    package = pkgs.clementine;
  };
in
{
  home.packages = [
    clementineWrapped
    pkgs.mprisence
  ];

  xdg.configFile."mprisence/config.toml".source =
    (pkgs.formats.toml { }).generate "mprisence-config.toml"
      {
        allowed_players = [ "player:clementine" ];
        web_player_enabled = false;
        # Keep local cover images private instead of uploading them to Catbox/ImgBB.
        cover.provider.provider = [ ];
      };

  systemd.user.services.mprisence = {
    Unit = {
      Description = "Discord Rich Presence for Clementine";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = lib.getExe pkgs.mprisence;
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
