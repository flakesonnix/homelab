{ pkgs }:
pkgs.runCommand "jellyfin-ldap-migration" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 - <<'PY'
  from pathlib import Path
  import sqlite3
  import subprocess
  import tempfile
  import xml.etree.ElementTree as ET

  root = Path(tempfile.mkdtemp())
  (root / "data").mkdir()
  config = root / "plugins/configurations/LDAP-Auth.xml"
  config.parent.mkdir(parents=True)
  config.write_text("<PluginConfiguration><LdapUsers><User>preserved</User></LdapUsers></PluginConfiguration>")
  password = root / "bind-password"
  password.write_text('fixture<&>"password')
  database = root / "data/jellyfin.db"
  with sqlite3.connect(database) as db:
      db.execute("CREATE TABLE Users (Id TEXT, Name TEXT, AuthenticationProviderId TEXT, PasswordResetProviderId TEXT)")
      db.execute("INSERT INTO Users VALUES ('keep-id', 'lucy', 'local', 'local-reset')")
  def migrate():
      subprocess.run(["python3", "${../scripts/jellyfin-ldap.py}", str(root), str(password)], check=True)
  migrate()
  migrate()
  provider = "Jellyfin.Plugin.LDAP_Auth.LdapAuthenticationProviderPlugin"
  with sqlite3.connect(database) as db:
      assert db.execute("SELECT * FROM Users").fetchall() == [("keep-id", "lucy", provider, provider)]
  with sqlite3.connect(root / "data/jellyfin.pre-ldap.db") as db:
      assert db.execute("SELECT AuthenticationProviderId FROM Users").fetchone() == ("local",)
  tree = ET.parse(config)
  assert tree.findtext("LdapBindPassword") == password.read_text()
  assert tree.findtext("LdapUsers/User") == "preserved"
  assert tree.findtext("AllowPassChange") == "false"
  assert config.stat().st_mode & 0o777 == 0o600
  with sqlite3.connect(database) as db:
      db.execute("ALTER TABLE Users RENAME TO UnexpectedUsers")
  result = subprocess.run(["python3", "${../scripts/jellyfin-ldap.py}", str(root), str(password)], capture_output=True)
  assert result.returncode != 0
  print("LDAP provider migration, history preservation, escaping and fail-closed schema check passed")
  PY
  touch "$out"
''
