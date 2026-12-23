{
  pkgs,
  lib,
  self,
}:
let
  # homeEnv (modules/nixos/home-env.nix) is the aggregated replacement
  # for the HM lucy user: packages/files/systemdUserServices below are
  # its option surface (systemdUserServices carries unit names only).
  homeEnv = self.nixosConfigurations.p53.config.homeEnv.lucy;
  rpcConfig = homeEnv.files.".config/mprisence/config.toml".source;
  clementineWrapped = lib.findFirst (p: lib.getName p == "clementine") null homeEnv.packages;
  vesktopWrapped = lib.findFirst (p: lib.getName p == "vesktop") null homeEnv.packages;
  # Unit text is not exposed by the homeEnv option, so assert it on the
  # subsystem data homeEnv aggregated it from.
  clementineData = import ../home/lucy/programs/clementine.nix {
    inherit lib pkgs;
    wrappers = self.inputs.wrappers;
  };
  unit = clementineData.systemdUserServices."mprisence.service";
in
assert lib.any (p: lib.getName p == "clementine") homeEnv.packages;
assert lib.any (p: lib.getName p == "mprisence") homeEnv.packages;
assert clementineWrapped != null && clementineWrapped.outPath != pkgs.clementine.outPath;
assert vesktopWrapped != null && vesktopWrapped.outPath != pkgs.vesktop.outPath;
assert homeEnv.files ? ".config/mprisence/config.toml";
assert homeEnv.files ? ".config/vesktop/settings.json";
assert lib.elem "mprisence.service" homeEnv.systemdUserServices;
assert lib.elem "ExecStart=${lib.getExe pkgs.mprisence}" (lib.splitString "\n" unit.text);
assert lib.hasInfix "Restart=on-failure" unit.text && lib.hasInfix "RestartSec=5" unit.text;
assert lib.hasInfix "After=graphical-session.target" unit.text;
assert lib.hasInfix "PartOf=graphical-session.target" unit.text;
assert lib.hasInfix "WantedBy=graphical-session.target" unit.text;
assert unit.wantedBy == [ "graphical-session.target" ];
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
