"""Device selection for the LAN router; reachable only via Caddy's SSO vhost."""

import fcntl
import os
import re
import socket
import subprocess
import sys
import time
from contextlib import contextmanager
from html import escape
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from socketserver import UnixStreamServer
from urllib.parse import parse_qs


STATE = Path(os.environ["STATE_DIRECTORY"]) / "devices"
ORIGIN = "https://vpn.home.arpa"


def valid_mac(mac):
    return (
        re.fullmatch(r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}", mac)
        and not int(mac[:2], 16) & 1
        and mac != "00:00:00:00:00:00"
    )


@contextmanager
def locked():
    with STATE.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def selected():
    devices = set(STATE.read_text().split()) if STATE.exists() else set()
    if not all(map(valid_mac, devices)):
        raise ValueError(f"Invalid MAC in {STATE}")
    return devices


def persist(devices):
    staged = STATE.with_suffix(".new")
    with staged.open("w") as f:
        f.write("".join(mac + "\n" for mac in sorted(devices)))
        f.flush()
        os.fsync(f.fileno())
    staged.replace(STATE)
    dirfd = os.open(STATE.parent, os.O_DIRECTORY)
    try:
        os.fsync(dirfd)
    finally:
        os.close(dirfd)


def nft(script):
    subprocess.run(
        [os.environ["LAN_VPN_NFT"], "-f", "-"], input=script, text=True, check=True
    )


def set_commands(devices):
    for spec in ("inet lan_vpn", "bridge lan_vpn_dns"):
        yield f"flush set {spec} vpn_macs\n"
        if devices:
            yield f"add element {spec} vpn_macs {{ {', '.join(sorted(devices))} }}\n"


def leases():
    try:
        lines = Path(os.environ["LAN_VPN_LEASES"]).read_text(errors="replace").splitlines()
    except OSError:
        return {}
    found = {}
    for line in lines:
        fields = line.split()
        if len(fields) >= 5:
            expiry, mac, address, name, _ = fields[:5]
            if expiry.isdecimal() and (int(expiry) == 0 or int(expiry) > time.time()):
                if valid_mac(mac):
                    found[mac] = (name if name != "*" else "–", address)
    return found


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        # Unix sockets do not supply a peer IP address.
        print(fmt % args, file=sys.stderr)

    def do_GET(self):
        if self.path != "/":
            self.send_error(404)
            return
        try:
            with locked():
                active = selected()
        except (OSError, ValueError) as error:
            print(error, file=sys.stderr)
            self.send_error(503, "Could not read VPN selection")
            return
        known = leases()
        rows = []
        for mac in sorted(active | known.keys(), key=lambda m: (known.get(m, ("", "")), m)):
            name, address = map(escape, known.get(mac, ("–", "Kein aktiver DHCP-Lease")))
            action, button = ("off", "Direkt nutzen") if mac in active else ("on", "VPN nutzen")
            status = "Mullvad" if mac in active else "Direkt"
            rows.append(f"""<tr><td>{name}</td><td>{address}</td><td><code>{mac}</code></td>
<td>{status}</td><td><form method="post" action="/">
<input type="hidden" name="mac" value="{mac}">
<button name="mode" value="{action}">{button}</button></form></td></tr>""")
        page = f"""<!doctype html>
<html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>LAN-VPN</title>
<style>
:root {{color-scheme:light dark}} body {{font:1rem system-ui;max-width:60rem;margin:2rem auto;padding:0 1rem}}
td,th {{padding:.4rem;text-align:left}} .table {{overflow-x:auto}} button,input {{font:inherit}}
</style>
<h1>Mullvad für LAN-Geräte</h1>
<p>Die Auswahl wird pro MAC-Adresse gespeichert. Andere Geräte nutzen weiterhin den direkten Zugang.
Geräte mit VPN nutzen Mullvad für IPv4 und öffentliches DNS statt AdGuard.
IPv6 ins Internet bleibt für diese Geräte gesperrt.
Fällt der Tunnel aus, bleibt der direkte Internetzugang gesperrt. Lokale Dienste bleiben erreichbar.</p>
<div class="table"><table><thead><tr><th>Gerät</th><th>IPv4</th><th>MAC</th>
<th>Ausgewählt</th><th>Umschalten</th></tr></thead><tbody>{"".join(rows)}</tbody></table></div>
<h2>Gerät ohne DHCP-Lease</h2>
<form method="post" action="/">
<label>MAC-Adresse <input name="mac" placeholder="00:11:22:33:44:55" required maxlength="17"></label>
<button name="mode" value="on">VPN nutzen</button></form>
<p>Verwende eine feste MAC-Adresse pro Netzwerk. Nach dem Umschalten ggf. bestehende Verbindungen neu öffnen.
Prüfe den Ausgang auf dem Gerät mit <a href="https://mullvad.net/check">Mullvad Check</a>.</p>
</html>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(page)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(page)

    def do_POST(self):
        if self.path != "/":
            self.send_error(404)
            return
        if self.headers.get("Origin") != ORIGIN:
            self.send_error(403)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 256:
                raise ValueError()
            fields = parse_qs(self.rfile.read(length).decode(), max_num_fields=2)
            (mac,), (mode,) = fields["mac"], fields["mode"]
            mac = mac.lower()
            if not valid_mac(mac) or mode not in ("on", "off"):
                raise ValueError()
        except (KeyError, ValueError):
            self.send_error(400, "Invalid device or mode")
            return
        try:
            with locked():
                old = selected()
                new = old | {mac} if mode == "on" else old - {mac}
                if old != new:
                    persist(new)
                    try:
                        nft("".join(set_commands(new)))
                    except (OSError, subprocess.CalledProcessError):
                        persist(old)
                        # Resync nftables with the rolled-back state
                        # (best effort: the file is authoritative again).
                        try:
                            nft("".join(set_commands(old)))
                        except Exception:
                            pass
                        raise
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(error, file=sys.stderr)
            self.send_error(503, "Could not change VPN selection")
            return
        self.send_response(303)
        self.send_header("Location", "/")
        self.end_headers()

    def setup(self):
        self.request.settimeout(10)
        super().setup()


if len(sys.argv) != 2 or sys.argv[1] not in ("load", "unload", "serve"):
    print("usage: lan-vpn.py {load|unload|serve}", file=sys.stderr)
    sys.exit(2)

if sys.argv[1] == "load":
    with locked():
        nft(Path(os.environ["LAN_VPN_RULES"]).read_text() + "".join(set_commands(selected())))
elif sys.argv[1] == "unload":
    with locked():
        nft("destroy table inet lan_vpn\ndestroy table bridge lan_vpn_dns\n")
elif sys.argv[1] == "serve":
    with UnixStreamServer("", Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)  # systemd socket activation
        server.serve_forever()
