{
  pkgs,
  lib,
  self,
}:
let
  home = self.nixosConfigurations.p53.config.home-manager.users.lucy;
  unit = home.systemd.user.services.mprisence;
  rpcConfig = home.xdg.configFile."mprisence/config.toml".source;
in
assert lib.any (p: lib.getName p == "clementine") home.home.packages;
assert lib.any (p: lib.getName p == "mprisence") home.home.packages;
assert home.programs.vesktop.enable;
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
  test -x ${lib.getExe pkgs.clementine}
  test -f ${pkgs.clementine}/share/applications/org.clementine_player.Clementine.desktop
  touch "$out"
''
