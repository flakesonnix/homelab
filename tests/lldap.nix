{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.lldap.config.config;
  seedScript = pkgs.writeText "lldap-seed.sh" guest.systemd.services.lldap-seed.script;
in
assert guest.services.lldap.enable;
assert host.sops.secrets."lldap/users/natasha".path == "/run/secrets/lldap/users/natasha";
assert lib.any (share: share.source == "/run/secrets/lldap" && share.readOnly) guest.microvm.shares;
pkgs.runCommand "lldap-seed-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 - ${seedScript} <<'PY'
  import json
  import re
  import sys
  from pathlib import Path

  script = Path(sys.argv[1]).read_text()

  def seed(kind):
      path = re.search(r"/nix/store/[^\s]+-lldap-seed-" + kind + r"\.json", script)
      assert path, f"missing {kind} seed"
      return json.loads(Path(path.group()).read_text())

  users = seed("users")
  assert len({user["id"] for user in users}) == len(users)
  assert {"lucy", "mopidy", "test", "natasha"} <= {user["id"] for user in users}
  natasha = next(user for user in users if user["id"] == "natasha")
  assert natasha == {
      "id": "natasha",
      "email": "n@gelbetasse.org",
      "displayName": "Natasha",
      "firstName": "Natasha",
      "lastName": "",
      "passwordFile": "/run/lldap/users/natasha",
  }
  assert {"admins", "users"} <= set(seed("groups"))
  assert {
      membership["group"]
      for membership in seed("memberships")
      if membership["user"] == "natasha"
  } == {"admins", "users"}
  print("Natasha identity, secret wiring and admin memberships verified")
  PY
  touch "$out"
''
