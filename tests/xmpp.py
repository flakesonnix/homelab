import base64
import os
import socket
import ssl
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def receive_until(sock, marker):
    data = b""
    while marker not in data:
        chunk = sock.recv(16384)
        if not chunk:
            raise AssertionError(f"stream closed before {marker!r}: {data!r}")
        data += chunk
    return data


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "data").mkdir()
    (root / "certs").mkdir()
    for domain in ("nix2twink.gay", "chat.nix2twink.gay"):
        subprocess.run([
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-keyout", str(root / "certs" / f"{domain}.key"),
            "-out", str(root / "certs" / f"{domain}.crt"),
            "-days", "2", "-subj", f"/CN={domain}",
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    mock_bin = root / "bin"
    mock_bin.mkdir()
    (mock_bin / "runuser").write_text('''#!/bin/sh
for arg do remote="$arg"; done
name=${remote##*/}
cat "$CERT_FIXTURES/$name"
''')
    (mock_bin / "systemctl").write_text('''#!/bin/sh
if [ "$1" = is-active ]; then exit 0; fi
printf '%s\\n' "$*" >> "$SYSTEMCTL_LOG"
''')
    for executable in mock_bin.iterdir():
        executable.chmod(0o755)
    cert_script = Path(sys.argv[2]).read_text()
    cert_script = cert_script.replace('/var/lib/prosody-xmpp-tls', str(root / 'synced'))
    cert_script = cert_script.replace('-o root -g prosody ', '')
    cert_env = dict(os.environ, PATH=f"{mock_bin}:{os.environ['PATH']}",
                    CERT_FIXTURES=str(root / "certs"), SYSTEMCTL_LOG=str(root / "restarts"))
    subprocess.run(["bash", "-c", cert_script], env=cert_env, check=True)
    assert (root / "synced" / "nix2twink.gay.key").read_bytes() == (root / "certs" / "nix2twink.gay.key").read_bytes()
    assert len((root / "restarts").read_text().splitlines()) == 1
    subprocess.run(["bash", "-c", cert_script], env=cert_env, check=True)
    assert len((root / "restarts").read_text().splitlines()) == 1
    ports = set()
    while len(ports) < 3:
        ports.add(free_port())
    c2s, s2s, ldap_port = ports
    ldap_password = root / "ldap-password"
    ldap_password.write_text("fixture-admin-password\n")
    (root / "ldap-data").mkdir()
    ldap_config = root / "slapd.conf"
    ldap_config.write_text(f'''
include {os.environ["LDAP_SCHEMA"]}/core.schema
include {os.environ["LDAP_SCHEMA"]}/cosine.schema
include {os.environ["LDAP_SCHEMA"]}/inetorgperson.schema
pidfile {root}/slapd.pid
argsfile {root}/slapd.args
database mdb
maxsize 10485760
suffix "dc=home,dc=arpa"
rootdn "uid=admin,ou=people,dc=home,dc=arpa"
rootpw fixture-admin-password
directory {root}/ldap-data
overlay memberof
''')
    config = Path(sys.argv[1]).read_text()
    config = config.replace('/run/prosody-xmpp/prosody.pid', str(root / 'prosody.pid'))
    config = config.replace('/var/lib/prosody-xmpp-tls', str(root / 'certs'))
    config = config.replace('/var/lib/prosody-xmpp', str(root / 'data'))
    config = config.replace('c2s_ports = { 5223 }', f'c2s_ports = {{ {c2s} }}')
    config = config.replace('s2s_ports = { 5269 }', f's2s_ports = {{ {s2s} }}')
    config = config.replace('ldap://10.8.0.12:3890', f'ldap://127.0.0.1:{ldap_port}')
    config = config.replace('/run/credentials/prosody-xmpp.service/ldap-bind-password', str(ldap_password))
    config = config.replace('log = "*syslog"', 'log = "*console"')
    (root / "resolv.conf").write_text("nameserver 127.0.0.1\n")
    config = f'unbound = {{ resolvconf = "{root / "resolv.conf"}" }}\n' + config
    config_path = root / "prosody.cfg.lua"
    config_path.write_text(config)
    env = dict(os.environ, PROSODY_CONFIG=str(config_path))
    subprocess.run(["prosodyctl", "--config", str(config_path), "check", "config"], check=True, env=env)
    with (root / "log").open("w+") as log:
        ldap = subprocess.Popen([os.environ["LDAP_SLAPD"], "-f", str(ldap_config), "-h", f"ldap://127.0.0.1:{ldap_port}", "-d", "0"], stdout=log, stderr=log)
        for _ in range(100):
            try:
                with socket.create_connection(("127.0.0.1", ldap_port), timeout=1):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            raise AssertionError("LDAP did not start")
        ldif = '''dn: dc=home,dc=arpa
objectClass: domain
dc: home

dn: ou=people,dc=home,dc=arpa
objectClass: organizationalUnit
ou: people

dn: ou=groups,dc=home,dc=arpa
objectClass: organizationalUnit
ou: groups

dn: uid=lucy,ou=people,dc=home,dc=arpa
objectClass: inetOrgPerson
uid: lucy
cn: Lucy
sn: Test
userPassword: fixture-password

dn: uid=outsider,ou=people,dc=home,dc=arpa
objectClass: inetOrgPerson
uid: outsider
cn: Outsider
sn: Test
userPassword: fixture-password

dn: cn=users,ou=groups,dc=home,dc=arpa
objectClass: groupOfNames
cn: users
member: uid=lucy,ou=people,dc=home,dc=arpa
'''
        subprocess.run(["ldapadd", "-x", "-H", f"ldap://127.0.0.1:{ldap_port}", "-D", "uid=admin,ou=people,dc=home,dc=arpa", "-w", "fixture-admin-password"], input=ldif, text=True, check=True, stdout=log, stderr=log)
        process = subprocess.Popen(["prosody", "-F"], env=env, stdout=log, stderr=log)
        try:
            for port, namespace, domain, user, password, expected in (
                (c2s, "client", "nix2twink.gay", "lucy", "fixture-password", b"success"),
                (c2s, "client", "nix2twink.gay", "lucy", "wrong-password", b"failure"),
                (c2s, "client", "nix2twink.gay", "outsider", "fixture-password", b"failure"),
                (s2s, "server", "nix2twink.gay", None, None, None),
                (s2s, "server", "chat.nix2twink.gay", None, None, None),
            ):
                for _ in range(100):
                    if process.poll() is not None:
                        log.seek(0)
                        raise AssertionError(f"prosody exited: {log.read()}")
                    try:
                        sock = socket.create_connection(("127.0.0.1", port), timeout=1)
                        break
                    except OSError:
                        time.sleep(0.1)
                else:
                    raise AssertionError(f"port {port} did not open")
                with sock:
                    sock.settimeout(5)
                    stream = (f"<stream:stream to='{domain}' from='example.org' "
                              f"xmlns='jabber:{namespace}' xmlns:stream='http://etherx.jabber.org/streams' version='1.0'>").encode()
                    sock.sendall(stream)
                    features = receive_until(sock, b"</stream:features>")
                    assert b"starttls" in features, features
                    sock.sendall(b"<starttls xmlns='urn:ietf:params:xml:ns:xmpp-tls'/>")
                    receive_until(sock, b"proceed")
                    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
                    context.load_verify_locations(cafile=str(root / "certs" / f"{domain}.crt"))
                    with context.wrap_socket(sock, server_hostname=domain) as tls:
                        assert tls.version()
                        if namespace == "client":
                            tls.sendall(stream)
                            features = receive_until(tls, b"</stream:features>")
                            assert b"PLAIN" in features, features
                            credentials = base64.b64encode(f"\0{user}\0{password}".encode())
                            tls.sendall(b"<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>" + credentials + b"</auth>")
                            assert expected in receive_until(tls, expected)
        finally:
            process.terminate()
            process.wait(timeout=10)
            ldap.terminate()
            ldap.wait(timeout=10)
