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
            "-days", "1", "-subj", f"/CN={domain}",
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    c2s, s2s = free_port(), free_port()
    while s2s == c2s:
        s2s = free_port()
    config = Path(sys.argv[1]).read_text()
    config = config.replace('/run/prosody-xmpp/prosody.pid', str(root / 'prosody.pid'))
    config = config.replace('/var/lib/prosody-xmpp-tls', str(root / 'certs'))
    config = config.replace('/var/lib/prosody-xmpp', str(root / 'data'))
    config = config.replace('c2s_ports = { 5223 }', f'c2s_ports = {{ {c2s} }}')
    config = config.replace('s2s_ports = { 5269 }', f's2s_ports = {{ {s2s} }}')
    config = config.replace('log = "*syslog"', 'log = "*console"')
    (root / "resolv.conf").write_text("nameserver 127.0.0.1\n")
    config = f'unbound = {{ resolvconf = "{root / "resolv.conf"}" }}\n' + config
    config_path = root / "prosody.cfg.lua"
    config_path.write_text(config)
    env = dict(os.environ, PROSODY_CONFIG=str(config_path))
    subprocess.run(["prosodyctl", "--config", str(config_path), "check", "config"], check=True, env=env)
    subprocess.run(["prosodyctl", "--config", str(config_path), "register", "lucy", "nix2twink.gay", "fixture-password"], check=True, env=env)
    with (root / "log").open("w+") as log:
        process = subprocess.Popen(["prosody", "-F"], env=env, stdout=log, stderr=log)
        try:
            for port, namespace, domain in ((c2s, "client", "nix2twink.gay"),
                                            (s2s, "server", "nix2twink.gay"),
                                            (s2s, "server", "chat.nix2twink.gay")):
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
                            credentials = base64.b64encode(b"\0lucy\0fixture-password")
                            tls.sendall(b"<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>" + credentials + b"</auth>")
                            assert b"success" in receive_until(tls, b"success")
        finally:
            process.terminate()
            process.wait(timeout=10)
