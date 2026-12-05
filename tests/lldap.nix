{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.lldap.config.config;
  seedScript = pkgs.writeText "lldap-seed.sh" guest.systemd.services.lldap-seed.script;
  posixConfig = lib.last (
    lib.splitString " " guest.systemd.services.lldap-posix-seed.serviceConfig.ExecStart
  );
  nativeBuildInputs = [
    pkgs.python3
    pkgs.jq
  ];
in
assert guest.services.lldap.enable;
assert guest.services.lldap.settings.ldaps_options.enabled;
assert guest.services.lldap.settings.ldaps_options.port == 6360;
assert builtins.elem 6360 guest.networking.firewall.allowedTCPPorts;
assert guest.systemd.services.lldap-linux-setup.serviceConfig.UMask == "0077";
assert guest.systemd.services.lldap-linux-setup.serviceConfig.User == "lldap";
assert builtins.elem "lldap-seed.service" guest.systemd.services.lldap-posix-seed.after;
assert !(host.sops.secrets ? "lldap/users/natasha");
assert lib.any (share: share.source == "/run/secrets/lldap" && share.readOnly) guest.microvm.shares;
pkgs.runCommand "lldap-seed-check" { inherit nativeBuildInputs; } ''
  python3 - ${seedScript} <<'PY'
  import json
  import os
  import re
  import shlex
  import subprocess
  import sys
  from pathlib import Path
  from tempfile import TemporaryDirectory

  script = Path(sys.argv[1]).read_text()

  def seed_path(kind):
      path = re.search(r"/nix/store/[^\s]+-lldap-seed-" + kind + r"\.json", script)
      assert path, f"missing {kind} seed"
      return Path(path.group())

  def seed(kind):
      return json.loads(seed_path(kind).read_text())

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
  }
  assert {"admins", "users", "linux-users", "lldap_strict_readonly"} <= set(seed("groups"))
  assert {
      membership["group"]
      for membership in seed("memberships")
      if membership["user"] == "natasha"
  } == {"admins", "users", "linux-users"}
  lookup = next(user for user in users if user["id"] == "sssd-smolkitten")
  assert lookup["passwordFile"] == "/var/lib/lldap/linux/sssd-smolkitten-password"
  assert {
      membership["group"]
      for membership in seed("memberships")
      if membership["user"] == lookup["id"]
  } == {"lldap_strict_readonly"}
  with TemporaryDirectory() as directory:
      root = Path(directory)
      bin_dir = root / "bin"
      bin_dir.mkdir()
      (root / "admin-password").write_text("fixture-admin-password")
      (root / "users").mkdir()
      # A stale staged password must not make an unmanaged user declarative.
      (root / "users/natasha").write_text("stale-fixture-password")
      fixture_users = []
      for user in users:
          fixture = dict(user)
          if user.get("passwordFile"):
              password_file = root / "users" / user["id"]
              password_file.write_text("fixture-managed-password")
              fixture["passwordFile"] = str(password_file)
          fixture_users.append(fixture)
      (root / "users.json").write_text(json.dumps(fixture_users))

      response = {
          "token": "fixture-token",
          "data": {
              "users": [{"id": user["id"]} for user in users],
              "updateUser": {"ok": True},
              "groups": [{"id": index, "displayName": name}
                         for index, name in enumerate(seed("groups"), 1)],
              "group": {"users": [{"id": user["id"]} for user in users]},
          },
      }
      curl = bin_dir / "curl"
      curl.write_text(
          "#!${pkgs.python3}/bin/python3\n"
          "import sys\n"
          "args = sys.argv[1:]\n"
          "if '@-' in args:\n    sys.stdin.read()\n"
          "if '-o' not in args:\n    print(" + repr(json.dumps(response)) + ")\n"
          "if '-w' in args:\n    print('200')\n"
      )
      curl.chmod(0o755)
      setter = bin_dir / "set-password"
      calls = root / "password-calls"
      setter.write_text(
          "#!${pkgs.runtimeShell}\nprintf '%s\\n' \"$*\" >> " + shlex.quote(str(calls)) + "\n"
      )
      setter.chmod(0o755)
      fixture_script = script.replace(str(seed_path("users")), str(root / "users.json"))
      fixture_script = fixture_script.replace("/run/lldap/admin-password", str(root / "admin-password"))
      fixture_script = fixture_script.replace("${pkgs.lldap}/bin/lldap_set_password", str(setter))
      result = subprocess.run(
          ["bash", "-e", "-c", fixture_script],
          env=os.environ | {"PATH": str(bin_dir) + os.pathsep + os.environ["PATH"]},
          stdin=subprocess.DEVNULL,
          text=True, capture_output=True, check=True,
      )
      assert "ERROR:" not in result.stdout + result.stderr, result.stdout + result.stderr
      changed = set()
      for call in calls.read_text().splitlines():
          args = shlex.split(call)
          changed.add(args[args.index("--username") + 1])
      assert changed == {"lucy", "mopidy", "test", "sssd-smolkitten"}, changed
      assert "user natasha has no password file, skipped" in result.stdout
  print("Natasha identity and admin groups verified; unmanaged password is never reset")
  PY
  python3 ${./lldap-posix.py} ${../scripts/lldap-posix.py} ${posixConfig}
  touch "$out"
''
