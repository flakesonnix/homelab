"""Install LDAP settings and migrate existing users without losing history."""
import os
from pathlib import Path
import sqlite3
import sys
import xml.etree.ElementTree as ET

data = Path(sys.argv[1] if len(sys.argv) > 1 else "/var/lib/jellyfin")
password_file = Path(sys.argv[2] if len(sys.argv) > 2 else "/run/secrets/jellyfin-ldap/bind-password")
provider = "Jellyfin.Plugin.LDAP_Auth.LdapAuthenticationProviderPlugin"
config_path = data / "plugins/configurations/LDAP-Auth.xml"
config_path.parent.mkdir(parents=True, exist_ok=True)
tree = ET.parse(config_path) if config_path.exists() else ET.ElementTree(ET.Element("PluginConfiguration"))
root = tree.getroot()
settings = {
    "LdapServer": "10.8.0.12",
    "LdapPort": "3890",
    "UseSsl": "false",
    "UseStartTls": "false",
    "SkipSslVerify": "false",
    "LdapBindUser": "uid=admin,ou=people,dc=home,dc=arpa",
    "LdapBindPassword": password_file.read_text().strip(),
    "LdapBaseDn": "ou=people,dc=home,dc=arpa",
    "LdapSearchFilter": "(objectClass=person)",
    "LdapAdminFilter": "(memberOf=cn=admins,ou=groups,dc=home,dc=arpa)",
    "LdapSearchAttributes": "uid,mail",
    "LdapUidAttribute": "uid",
    "LdapUsernameAttribute": "uid",
    "AllowPassChange": "false",
    "CreateUsersFromLdap": "true",
    "EnableAllFolders": "true",
}
for key, value in settings.items():
    element = root.find(key)
    if element is None:
        element = ET.SubElement(root, key)
    element.text = value
os.umask(0o077)
tree.write(config_path, encoding="utf-8", xml_declaration=True)
config_path.chmod(0o600)

database = data / "data/jellyfin.db"
if database.exists():
    with sqlite3.connect(database) as db:
        columns = {row[1] for row in db.execute("PRAGMA table_info(Users)")}
        required = {"AuthenticationProviderId", "PasswordResetProviderId"}
        if not required <= columns:
            raise RuntimeError("Unknown Jellyfin Users schema; refusing to leave local login enabled")
        # Back up before changing providers. Keep users, libraries and history.
        backup = database.with_name("jellyfin.pre-ldap.db")
        if not backup.exists():
            with sqlite3.connect(backup) as target:
                db.backup(target)
        db.execute(
            "UPDATE Users SET AuthenticationProviderId=?, PasswordResetProviderId=?",
            (provider, provider),
        )
