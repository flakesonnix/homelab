{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.p53.config;
  home = host.home-manager.users.lucy;
  conf = home.xdg.configFile."halloy/config.toml".source;
  secret = host.sops.secrets."halloy/ldap-password";
in
assert lib.any (p: lib.getName p == "halloy") home.home.packages;
assert secret.key == "lldap/users/lucy";
assert secret.owner == "lucy" && secret.mode == "0400";
assert secret.path == "/run/secrets/halloy/ldap-password";
assert toString secret.sopsFile == toString ../hosts/mireo/secrets.yaml;
pkgs.runCommand "halloy-soju-check"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.openssl
    ];
  }
  ''
    python3 - ${conf} <<'PY'
    import sys, tomllib
    with open(sys.argv[1], "rb") as f:
        config = tomllib.load(f)
    server = config["servers"]["mireo"]
    assert server["server"] == "mireo.home.arpa"
    assert server["port"] == 6697 and server["use_tls"] is True
    assert server["root_cert_path"] == "/etc/ssl/certs/lucy-ca.crt"
    assert server["nickname"] == "lucy"
    assert server["sasl"]["plain"] == {
        "username": "lucy", "password_file": "/run/secrets/halloy/ldap-password"
    }
    assert "password" not in server
    assert config["buffer"]["chathistory"]["infinite_scroll"] is True
    PY
    openssl verify -CAfile ${../pkgs/lucy-ca/root.crt} -verify_hostname mireo.home.arpa ${../pkgs/lucy-ca/wildcard.crt}
    ${lib.getExe pkgs.halloy} --version
    test -f ${pkgs.halloy}/share/applications/org.squidowl.halloy.desktop
    touch "$out"
  ''
