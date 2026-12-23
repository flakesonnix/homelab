{
  pkgs,
  lib,
  self,
}:
let
  home = self.nixosConfigurations.p53.config.home-manager.users.lucy;
  unit = home.systemd.user.services.mprisence;
  rpcConfig = home.xdg.configFile."mprisence/config.toml".source;
  clementineWrapped = lib.findFirst (p: lib.getName p == "clementine") null home.home.packages;
  vesktopWrapped = lib.findFirst (p: lib.getName p == "vesktop") null home.home.packages;
  vesktopSettings = home.home.activation.vesktopWritableSettings.data;
in
assert lib.any (p: lib.getName p == "clementine") home.home.packages;
assert lib.any (p: lib.getName p == "mprisence") home.home.packages;
assert clementineWrapped != null && clementineWrapped.outPath != pkgs.clementine.outPath;
assert vesktopWrapped != null && vesktopWrapped.outPath != pkgs.vesktop.outPath;
assert lib.hasInfix ''"arRPC":true'' vesktopSettings;
assert lib.hasInfix ''"customTitleBar":true'' vesktopSettings;
assert lib.hasInfix ''"discordBranch":"stable"'' vesktopSettings;
assert lib.hasInfix ''"minimizeToTray":true'' vesktopSettings;
assert lib.hasInfix ''"staticTitle":true'' vesktopSettings;
assert lib.hasInfix ''"theme":"dark"'' vesktopSettings;
assert lib.hasInfix ''"splashBackground":"${home.lib.stylix.colors.withHashtag.base00}"''
  vesktopSettings;
assert lib.hasInfix ''"splashColor":"${home.lib.stylix.colors.withHashtag.base0E}"''
  vesktopSettings;
assert unit.Service.ExecStart == [ (lib.getExe pkgs.mprisence) ];
assert unit.Service.Restart == "on-failure" && unit.Service.RestartSec == 5;
assert unit.Unit.After == [ "graphical-session.target" ];
assert unit.Unit.PartOf == [ "graphical-session.target" ];
assert unit.Install.WantedBy == [ "graphical-session.target" ];
pkgs.runCommand "clementine-rpc-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  export HOME="$TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config"
  mkdir -p "$XDG_CONFIG_HOME/mprisence"
  ln -s ${rpcConfig} "$XDG_CONFIG_HOME/mprisence/config.toml"
  ${lib.getExe pkgs.mprisence} config > resolved-config

  python3 - ${rpcConfig} <<'PY'
  import pathlib
  import re
  import sys
  import tomllib

  with open(sys.argv[1], "rb") as config_file:
      config = tomllib.load(config_file)
  assert config["allowed_players"] == ["player:clementine"]
  assert config["web_player_enabled"] is False
  assert config["cover"]["provider"]["provider"] == []

  resolved = pathlib.Path("resolved-config").read_text()
  values = dict(re.findall(
      r"^\s*(allowed_players|web_player_enabled|providers)\s*:\s*(.*?)\s*$",
      resolved, re.MULTILINE,
  ))
  assert values == {
      "allowed_players": '["player:clementine"]',
      "web_player_enabled": "false",
      "providers": "[]",
  }, values
  PY
  ${lib.getExe pkgs.mprisence} --version
  test -x ${lib.getExe clementineWrapped}
  test -f ${clementineWrapped}/share/applications/org.clementine_player.Clementine.desktop
  test -x ${lib.getExe vesktopWrapped}
  test -f ${vesktopWrapped}/share/applications/vesktop.desktop
  touch "$out"
''
