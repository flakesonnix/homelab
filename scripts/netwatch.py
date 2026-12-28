#!/usr/bin/env python3
"""netwatch: LAN inventory - all currently active/reachable IPs on the LAN.

Merged per scan (see Store.apply_scan):
  * active sweep: ICMP ping + TCP-connect fallback over --subnet(s)
  * kernel neighbor table (`ip -json neigh`, ARP/NDP) - L2 truth (MAC)
  * dnsmasq leases file (hostname, MAC, expiry for DHCP clients)
  * static --known-hosts JSON (name -> IPv4, rendered from vm-ips.nix
    by the NixOS module; shown as offline when a guest is down)

Modes:
  server (default)  HTTP on loopback: UI at /, JSON at /api/hosts,
                    POST /api/scan triggers an immediate rescan.
                    Put Caddy + ldap-guard in front (see mireo Caddy).
  --once            one scan, print a table (--json for JSON), exit.
  --selftest        offline unit test of the merge logic (fixtures).
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import re
import socket
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PROBE_PORTS_DEFAULT = [22, 80, 443]
REACHABLE_NEIGH_STATES = {"REACHABLE", "PERMANENT"}
# Well-known OUIs (first three octets). Locally administered addresses
# (second hex digit odd) are reported generically below, except the
# sanctioned QEMU/KVM prefix 52:54:00 which is locally administered too.
OUI_VENDORS = {
    "52:54:00": "QEMU/KVM",
    "08:00:27": "VirtualBox",
    "00:0c:29": "VMware",
    "00:15:5d": "Hyper-V",
    "b8:27:eb": "Raspberry Pi",
    "dc:a6:32": "Raspberry Pi",
    "e4:5f:01": "Raspberry Pi",
    "00:1b:21": "Intel",
    "00:0d:b9": "Fritz!Box (AVM)",
    "9c:b6:d0": "AVM",
    "cc:67:5f": "AVM",
}


def vendor_for(mac: str) -> str:
    if not mac:
        return ""
    mac = mac.lower()
    oui = ":".join(mac.split(":")[:3])
    if oui in OUI_VENDORS:
        return OUI_VENDORS[oui]
    parts = mac.split(":")
    if len(parts) == 6 and len(parts[0]) == 2:
        try:
            if int(parts[0], 16) & 0x02:
                return "lokal verwaltet"
        except ValueError:
            pass
    return "unbekannt"


def ip_sort_key(ip: str):
    addr = ipaddress.ip_address(ip)
    return (addr.version, int(addr))


def _visible_ip(ip: str) -> bool:
    """Keep routable LAN addresses; drop loopback/multicast/link-local."""
    try:
        addr = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return not (addr.is_loopback or addr.is_multicast or addr.is_link_local)


def parse_leases(text: str) -> list[dict]:
    """dnsmasq lease file: <expiry-epoch|0> <mac> <ip> <hostname|*> <id>."""
    out = []
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 4 or parts[0].startswith("#"):
            continue
        try:
            expiry = int(parts[0])
        except ValueError:
            continue
        host = parts[3] if parts[3] not in ("*", "") else None
        out.append(
            {"mac": parts[1].lower(), "ip": parts[2], "hostname": host, "expires": expiry}
        )
    return out


def parse_neigh_json(entries: list, iface: str = "") -> list[dict]:
    out = []
    for e in entries:
        ip = e.get("dst", "")
        if not ip or not _visible_ip(ip):
            continue
        if iface and e.get("dev") not in (iface, None):
            continue
        # iproute2 JSON appears in the wild as both "REACHABLE" and
        # ["REACHABLE"]; normalize either shape.
        state = e.get("state") or ""
        if isinstance(state, list):
            state = state[0] if state else ""
        out.append(
            {
                "ip": ip,
                "mac": (e.get("lladdr") or "").lower() or None,
                "dev": e.get("dev", ""),
                "state": str(state).upper(),
            }
        )
    return out


_NEIGH_TEXT_RE = re.compile(
    r"^(\S+)\s+dev\s+(\S+)(?:\s+lladdr\s+(\S+))?.*?\s([A-Z]+)\s*$"
)


def parse_neigh_text(text: str, iface: str = "") -> list[dict]:
    """Fallback for `ip neigh show` plain output."""
    out = []
    for line in text.splitlines():
        m = _NEIGH_TEXT_RE.match(line.strip())
        if not m:
            continue
        ip, dev, mac, state = m.groups()
        if iface and dev != iface:
            continue
        if not _visible_ip(ip):
            continue
        out.append(
            {
                "ip": ip,
                "mac": mac.lower() if mac else None,
                "dev": dev,
                "state": state.upper(),
            }
        )
    return out


def read_neigh(iface: str = "") -> list[dict]:
    # NOTE: `ip neigh show family inet` is invalid on current iproute2
    # (family selector is `ip -family inet neigh show`); a bare
    # `neigh show` returns both families in one JSON array.
    cmd = ["ip", "-json", "neigh", "show"]
    if iface:
        cmd += ["dev", iface]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return []
    if r.returncode != 0:
        return []
    try:
        return parse_neigh_json(json.loads(r.stdout), iface)
    except (ValueError, TypeError, AttributeError):
        return parse_neigh_text(r.stdout, iface)


def read_leases(path: str) -> list[dict]:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return parse_leases(f.read())
    except OSError:
        return []


def sweep_targets(subnets: list[str]) -> list[str]:
    targets = []
    for sn in subnets:
        try:
            net = ipaddress.ip_network(sn, strict=False)
        except ValueError:
            print(f"netwatch: bad subnet {sn!r}, skipped", file=sys.stderr)
            continue
        if net.num_addresses > 4096:
            print(f"netwatch: subnet {sn} too large to sweep, skipped", file=sys.stderr)
            continue
        targets += [str(h) for h in net.hosts()]
    return targets


def _tcp_open(ip: str, port: int, timeout: float = 0.3) -> bool:
    try:
        with socket.create_connection((ip, port), timeout=timeout):
            return True
    except OSError:
        return False


def run_sweep(subnets: list[str], probe_ports: list[int], ping_bin: str = "ping") -> dict:
    """Return {ip: {ping: bool, ports: [int]}} for every target."""
    targets = sweep_targets(subnets)

    def probe(ip: str):
        ping_ok = False
        try:
            r = subprocess.run(
                [ping_bin, "-n", "-c", "1", "-W", "1", ip],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
                check=False,
            )
            ping_ok = r.returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            pass
        ports = [p for p in probe_ports if _tcp_open(ip, p)]
        return ip, {"ping": ping_ok, "ports": ports}

    results = {}
    if not targets:
        return results
    with ThreadPoolExecutor(max_workers=64) as ex:
        for ip, res in ex.map(probe, targets):
            results[ip] = res
    return results


def reverse_dns(ip: str):
    try:
        name = socket.gethostbyaddr(ip)[0]
    except (OSError, UnicodeError):
        return None
    for suffix in (".intrnl.home.arpa", ".home.arpa", ".local"):
        if name.endswith(suffix):
            name = name[: -len(suffix)]
            break
    return name or None


class Store:
    """Merged inventory. Identity: MAC when known, else IP."""

    def __init__(self):
        self.hosts = {}  # key -> record
        self.by_ip = {}  # ip -> key
        self.by_mac = {}  # mac -> key

    def _new(self, key):
        rec = {
            "key": key,
            "mac": None,
            "ipv4": set(),
            "ipv6": set(),
            "name_static": None,
            "name_lease": None,
            "name_dns": None,
            "sources": set(),
            "online": False,
            "neigh_state": None,
            "lease_expires": None,
            "open_ports": set(),
            "first_seen": None,
            "last_seen": None,
        }
        self.hosts[key] = rec
        return rec

    def _ensure(self, mac=None, ip=None):
        mac = mac.lower() if mac else None
        rec_mac = self.hosts.get(self.by_mac[mac]) if mac and mac in self.by_mac else None
        rec_ip = self.hosts.get(self.by_ip[ip]) if ip and ip in self.by_ip else None
        if rec_mac is not None and rec_ip is not None and rec_mac is not rec_ip:
            # IP known under one identity, MAC under another (address
            # moved between devices): MAC wins, the IP moves over.
            self._drop_ip(rec_ip, ip)
            rec_ip = None
        rec = rec_mac or rec_ip
        if rec is None:
            key = mac or f"ip:{ip}"
            rec = self._new(key)
        if mac:
            rec["mac"] = mac
            self.by_mac[mac] = rec["key"]
        if ip:
            self.by_ip[ip] = rec["key"]
            if ":" in ip:
                rec["ipv6"].add(ip)
            else:
                rec["ipv4"].add(ip)
        return rec

    def _drop_ip(self, rec, ip):
        self.by_ip.pop(ip, None)
        (rec["ipv6"] if ":" in ip else rec["ipv4"]).discard(ip)

    def apply_scan(self, *, neigh, leases, known, sweep, ula_prefix, now):
        for rec in self.hosts.values():
            rec["sources"] = set()
            rec["online"] = False
            rec["neigh_state"] = None
            rec["open_ports"] = set()
            rec["name_lease"] = None
            rec["lease_expires"] = None

        # Static inventory (also: offline guests/devices stay visible).
        for name, ip in (known or {}).items():
            rec = self._ensure(ip=ip)
            rec["name_static"] = name
            rec["sources"].add("statisch")
            if ula_prefix and ":" not in ip:
                try:
                    last = str(ipaddress.ip_address(ip)).split(".")[-1]
                except ValueError:
                    last = None
                if last:
                    mirror = f"{ula_prefix}{last}"
                    if _visible_ip(mirror):
                        # Register the mirror on the same record so a
                        # later neigh hit by that IPv6 merges onto it.
                        rec["ipv6"].add(mirror)
                        self.by_ip[mirror] = rec["key"]

        # DHCP leases: hostname + expiry (+ MAC identity for both families).
        for lease in leases:
            if not _visible_ip(lease["ip"]):
                continue
            rec = self._ensure(mac=lease["mac"], ip=lease["ip"])
            if lease["hostname"]:
                rec["name_lease"] = lease["hostname"]
            rec["lease_expires"] = lease["expires"]
            if lease["expires"] == 0 or lease["expires"] > now:
                rec["sources"].add("dhcp")

        # Kernel neighbors: L2 truth. FAILED/INCOMPLETE carry no MAC.
        for n in neigh:
            if not n.get("mac") or n["state"] in ("FAILED", "INCOMPLETE"):
                continue
            rec = self._ensure(mac=n["mac"], ip=n["ip"])
            rec["neigh_state"] = n["state"]
            rec["sources"].add("nachbar")
            if n["state"] in REACHABLE_NEIGH_STATES:
                rec["online"] = True

        # Active sweep: ping or any open probe port = reachable now.
        for ip, res in (sweep or {}).items():
            rec = self._ensure(ip=ip)
            rec["sources"].add("sweep")
            rec["open_ports"] = set(res.get("ports") or [])
            if res.get("ping") or rec["open_ports"]:
                rec["online"] = True

        for rec in self.hosts.values():
            if rec["online"]:
                if rec["first_seen"] is None:
                    rec["first_seen"] = now
                rec["last_seen"] = now

    def set_dns_name(self, ip, name):
        key = self.by_ip.get(ip)
        if key and name:
            self.hosts[key]["name_dns"] = name

    def snapshot(self):
        def hostname(rec):
            return rec["name_lease"] or rec["name_static"] or rec["name_dns"]

        rows = []
        for rec in self.hosts.values():
            rows.append(
                {
                    "hostname": hostname(rec),
                    "mac": rec["mac"],
                    "vendor": vendor_for(rec["mac"]) if rec["mac"] else "",
                    "ipv4": sorted(rec["ipv4"], key=ip_sort_key),
                    "ipv6": sorted(rec["ipv6"], key=ip_sort_key),
                    "online": bool(rec["online"]),
                    "sources": sorted(rec["sources"]),
                    "neighState": rec["neigh_state"],
                    "leaseExpires": rec["lease_expires"],
                    "openPorts": sorted(rec["open_ports"]),
                    "firstSeen": rec["first_seen"],
                    "lastSeen": rec["last_seen"],
                }
            )
        rows.sort(
            key=lambda r: (
                not r["online"],
                ip_sort_key(r["ipv4"][0]) if r["ipv4"] else (6, 0),
                r["hostname"] or "",
            )
        )
        return rows


class Scanner:
    def __init__(self, args):
        self.iface = args.interface or ""
        self.subnets = args.subnet or []
        self.probe_ports = [int(p) for p in (args.probe_ports or "").split(",") if p.strip()]
        self.leases_path = args.leases
        self.ula_prefix = args.ula_prefix or ""
        self.no_sweep = args.no_sweep
        self.no_rdns = args.no_rdns
        self.known = {}
        if args.known_hosts:
            try:
                with open(args.known_hosts, encoding="utf-8") as f:
                    self.known = json.load(f)
            except (OSError, ValueError) as e:
                print(f"netwatch: known-hosts unreadable: {e}", file=sys.stderr)
        self.store = Store()
        self.lock = threading.Lock()
        self.scanning = threading.Event()
        self.last_scan_at = None
        self.scan_count = 0
        self.last_error = None

    def scan_once(self):
        if self.scanning.is_set():
            return False
        self.scanning.set()
        try:
            now = int(time.time())
            neigh = read_neigh(self.iface)
            leases = read_leases(self.leases_path)
            sweep = {} if self.no_sweep else run_sweep(self.subnets, self.probe_ports)
            with self.lock:
                self.store.apply_scan(
                    neigh=neigh,
                    leases=leases,
                    known=self.known,
                    sweep=sweep,
                    ula_prefix=self.ula_prefix,
                    now=now,
                )
                unnamed = [
                    r["ipv4"][0]
                    for r in self.store.snapshot()
                    if r["online"] and r["ipv4"] and not r["hostname"]
                ]
            if not self.no_rdns and unnamed:
                with ThreadPoolExecutor(max_workers=16) as ex:
                    futs = {ex.submit(reverse_dns, ip): ip for ip in unnamed}
                    for fut in as_completed(futs, timeout=5):
                        name = fut.result()
                        if name:
                            with self.lock:
                                self.store.set_dns_name(futs[fut], name)
            self.last_scan_at = now
            self.scan_count += 1
            self.last_error = None
            return True
        except Exception as e:  # noqa: BLE001 - keep the server alive on scan failures
            self.last_error = str(e)
            print(f"netwatch: scan failed: {e}", file=sys.stderr)
            return False
        finally:
            self.scanning.clear()

    def loop(self, interval):
        while True:
            self.scan_once()
            time.sleep(max(5, interval))


INDEX_HTML = """<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>netwatch – LAN-Übersicht</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; font-family: system-ui, sans-serif; background: #101418; color: #d7dee6; }
  header { padding: 1rem 1.25rem .5rem; display: flex; flex-wrap: wrap; gap: .5rem; align-items: center; }
  h1 { font-size: 1.25rem; margin: 0 1rem 0 0; }
  .chip { background: #1b232c; border: 1px solid #2b3742; border-radius: 999px; padding: .2rem .7rem; font-size: .85rem; }
  .chip b { color: #7ee2a0; }
  .controls { display: flex; flex-wrap: wrap; gap: .75rem; align-items: center; padding: .4rem 1.25rem 1rem; }
  input[type=search] { background: #171f27; color: inherit; border: 1px solid #2b3742; border-radius: .4rem; padding: .4rem .6rem; min-width: 240px; }
  button { background: #14532d; color: #eafff1; border: 1px solid #22734a; border-radius: .4rem; padding: .45rem .9rem; cursor: pointer; }
  button:disabled { opacity: .5; cursor: wait; }
  label { font-size: .9rem; display: inline-flex; gap: .35rem; align-items: center; }
  table { border-collapse: collapse; width: 100%; font-size: .92rem; }
  th, td { text-align: left; padding: .45rem .8rem; border-bottom: 1px solid #22303c; vertical-align: top; }
  th { color: #8fa6b8; font-weight: 600; font-size: .8rem; text-transform: uppercase; letter-spacing: .04em; }
  tr.offline { color: #74828f; }
  .dot { display: inline-block; width: .65rem; height: .65rem; border-radius: 50%; background: #4b5a68; margin-right: .4rem; }
  .on .dot { background: #3ecf6e; box-shadow: 0 0 6px #3ecf6e88; }
  .mono { font-family: ui-monospace, monospace; font-size: .88rem; }
  .ip6 { color: #8fa6b8; font-size: .82rem; }
  .vendor { color: #718596; font-size: .82rem; }
  .badge { display: inline-block; background: #1b2a3a; border: 1px solid #2c435c; color: #9fc3e8; border-radius: .3rem; padding: 0 .4rem; margin-right: .25rem; font-size: .78rem; }
  footer { padding: 1rem 1.25rem 2rem; color: #718596; font-size: .85rem; }
  #err { color: #ff9c9c; padding: 0 1.25rem; }
</style>
</head>
<body>
<header>
  <h1>Netzwerk-Übersicht (LAN)</h1>
  <span class="chip">online: <b id="n-online">–</b></span>
  <span class="chip">bekannt: <span id="n-known">–</span></span>
  <span class="chip">letzter Scan: <span id="last-scan">–</span></span>
  <span class="chip" id="scan-state">bereit</span>
</header>
<div class="controls">
  <input type="search" id="q" placeholder="Suche nach IP, Hostname, MAC …" autocomplete="off">
  <label><input type="checkbox" id="only-online"> Nur online</label>
  <label><input type="checkbox" id="show-offline" checked> Offline (bekannt) anzeigen</label>
  <button id="rescan" type="button">Jetzt scannen</button>
</div>
<p id="err"></p>
<table>
  <thead><tr>
    <th>Status</th><th>IP</th><th>Hostname</th><th>MAC</th><th>Hersteller</th>
    <th>Quelle</th><th>Offene Ports</th><th>Lease bis</th><th>Zuletzt gesehen</th>
  </tr></thead>
  <tbody id="rows"></tbody>
</table>
<footer>Quellen: aktiver Sweep (Ping/TCP), Kernel-Nachbartabelle (ARP/NDP),
DHCP-Leases (dnsmasq) und statische Inventory (vm-ips). Offline = bekannter
statischer Host, aktuell nicht erreichbar.</footer>
<script>
"use strict";
const $ = id => document.getElementById(id);
const fmtTime = ts => ts == null ? "–" : new Date(ts * 1000).toLocaleString("de-DE");
const fmtClock = ts => ts == null ? "–" : new Date(ts * 1000).toLocaleTimeString("de-DE", {hour: "2-digit", minute: "2-digit"});
function rel(ts) {
  if (ts == null) return "nie";
  const s = Math.max(0, Math.floor(Date.now() / 1000) - ts);
  if (s < 60) return "vor " + s + " s";
  if (s < 3600) return "vor " + Math.floor(s / 60) + " Min";
  if (s < 86400) return "vor " + Math.floor(s / 3600) + " Std";
  return "vor " + Math.floor(s / 86400) + " Tagen";
}
function el(tag, cls, text) {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text != null) n.textContent = text;
  return n;
}
function render(data) {
  const hosts = data.hosts || [];
  $("n-online").textContent = hosts.filter(h => h.online).length;
  $("n-known").textContent = hosts.length;
  $("last-scan").textContent = data.lastScanAt ? fmtTime(data.lastScanAt) : "–";
  $("scan-state").textContent = data.scanning ? "Scan läuft …" : "bereit";
  $("rescan").disabled = !!data.scanning;
  const q = $("q").value.trim().toLowerCase();
  const onlyOnline = $("only-online").checked;
  const showOffline = $("show-offline").checked;
  const tbody = $("rows");
  tbody.replaceChildren();
  for (const h of hosts) {
    if (onlyOnline && !h.online) continue;
    if (!showOffline && !h.online) continue;
    const hay = [h.hostname || "", h.mac || "", ...(h.ipv4 || []), ...(h.ipv6 || [])].join(" ").toLowerCase();
    if (q && !hay.includes(q)) continue;
    const tr = el("tr", h.online ? "on" : "offline");
    let td = el("td");
    td.appendChild(el("span", "dot"));
    td.appendChild(el("span", null, h.online ? "online" : "offline"));
    tr.appendChild(td);
    td = el("td", "mono");
    td.appendChild(el("div", null, (h.ipv4 || []).join(" ")));
    for (const ip6 of h.ipv6 || []) td.appendChild(el("div", "ip6", ip6));
    tr.appendChild(td);
    tr.appendChild(el("td", null, h.hostname || "–"));
    tr.appendChild(el("td", "mono", h.mac || "–"));
    tr.appendChild(el("td", "vendor", h.vendor || ""));
    td = el("td");
    for (const s of h.sources || []) td.appendChild(el("span", "badge", s));
    if (h.neighState) td.appendChild(el("span", "badge", h.neighState.toLowerCase()));
    tr.appendChild(td);
    tr.appendChild(el("td", "mono", (h.openPorts || []).join(", ") || "–"));
    td = el("td");
    if (h.leaseExpires == null) td.textContent = "–";
    else if (h.leaseExpires === 0) td.textContent = "unbefristet";
    else if (h.leaseExpires * 1000 < Date.now()) td.textContent = "abgelaufen " + fmtClock(h.leaseExpires);
    else td.textContent = "bis " + fmtClock(h.leaseExpires);
    tr.appendChild(td);
    tr.appendChild(el("td", null, h.lastSeen ? fmtTime(h.lastSeen) + " (" + rel(h.lastSeen) + ")" : "nie"));
    tbody.appendChild(tr);
  }
  $("err").textContent = data.lastError || "";
}
async function refresh() {
  try {
    const r = await fetch("/api/hosts", {cache: "no-store"});
    if (!r.ok) throw new Error("HTTP " + r.status);
    render(await r.json());
  } catch (e) {
    $("err").textContent = "API nicht erreichbar: " + e;
  }
}
$("rescan").addEventListener("click", async () => {
  $("rescan").disabled = true;
  try { await fetch("/api/scan", {method: "POST"}); } catch (e) { /* refresh zeigt Fehler */ }
  setTimeout(refresh, 800);
});
for (const id of ["q", "only-online", "show-offline"]) $(id).addEventListener("input", refresh);
refresh();
setInterval(refresh, 5000);
</script>
</body>
</html>
"""


def make_handler(scanner: Scanner):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):  # stdlib name
            sys.stderr.write("netwatch: %s\n" % (fmt % args))

        def _send(self, code, body, ctype):
            data = body.encode("utf-8") if isinstance(body, str) else body
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):  # http.server naming
            if self.path == "/":
                self._send(200, INDEX_HTML, "text/html; charset=utf-8")
            elif self.path == "/api/hosts":
                with scanner.lock:
                    hosts = scanner.store.snapshot()
                payload = {
                    "generatedAt": int(time.time()),
                    "scanning": scanner.scanning.is_set(),
                    "lastScanAt": scanner.last_scan_at,
                    "scanCount": scanner.scan_count,
                    "lastError": scanner.last_error,
                    "hosts": hosts,
                }
                self._send(200, json.dumps(payload), "application/json")
            elif self.path == "/healthz":
                self._send(200, json.dumps({"ok": True}), "application/json")
            else:
                self._send(404, "not found\n", "text/plain; charset=utf-8")

        def do_POST(self):
            if self.path == "/api/scan":
                if scanner.scanning.is_set():
                    self._send(200, json.dumps({"scanning": True, "started": False}), "application/json")
                    return
                threading.Thread(target=scanner.scan_once, daemon=True).start()
                self._send(202, json.dumps({"scanning": True, "started": True}), "application/json")
            else:
                self._send(404, "not found\n", "text/plain; charset=utf-8")

    return Handler


def print_table(rows):
    def pad(s, w):
        return str(s).ljust(w)

    print(pad("STATUS", 8), pad("IP", 16), pad("HOSTNAME", 24), pad("MAC", 18), "QUELLE")
    for r in rows:
        ips = r["ipv4"] or r["ipv6"]
        ip = ips[0] if ips else "-"
        print(
            pad("online" if r["online"] else "offline", 8),
            pad(ip, 16),
            pad(r["hostname"] or "-", 24),
            pad(r["mac"] or "-", 18),
            ",".join(r["sources"]),
        )


def selftest() -> int:
    now = 1700000000
    store = Store()
    neigh = parse_neigh_json(
        [
            {"dst": "10.8.0.2", "lladdr": "02:00:00:10:08:02", "dev": "br0", "state": ["REACHABLE"]},
            {"dst": "fd00:cafe:1::2", "lladdr": "02:00:00:10:08:02", "dev": "br0", "state": "STALE"},
            {"dst": "10.8.0.99", "dev": "br0", "state": "FAILED"},
            {"dst": "fe80::1", "lladdr": "aa:bb:cc:dd:ee:ff", "dev": "br0", "state": "REACHABLE"},
            {"dst": "10.8.0.77", "lladdr": "aa:bb:cc:dd:ee:01", "dev": "eth9", "state": "REACHABLE"},
        ],
        iface="br0",
    )
    # parse keeps FAILED (apply_scan drops it); fe80 + foreign dev filtered here
    assert len(neigh) == 3, neigh
    leases = parse_leases(
        f"{now + 3600} 02:00:00:10:08:02 10.8.0.2 grafana 01:02:00:00:10:08:02\n"
        f"{now - 10} aa:bb:cc:dd:ee:02 10.8.0.176 p53 *\n"
        "# comment line ignored\n"
    )
    assert len(leases) == 2, leases
    text_neigh = parse_neigh_text("10.8.0.5 dev br0 lladdr 02:00:00:10:08:05 REACHABLE\n")
    assert text_neigh[0]["mac"] == "02:00:00:10:08:05", text_neigh

    store.apply_scan(
        neigh=neigh,
        leases=leases,
        known={"grafana": "10.8.0.2", "drucker": "10.8.0.198"},
        sweep={"10.8.0.176": {"ping": True, "ports": []}, "10.8.0.50": {"ping": False, "ports": [22]}},
        ula_prefix="fd00:cafe:1::",
        now=now,
    )
    rows = {r["ipv4"][0]: r for r in store.snapshot() if r["ipv4"]}

    g = rows["10.8.0.2"]
    assert g["hostname"] == "grafana" and g["online"], g
    assert g["mac"] == "02:00:00:10:08:02" and "fd00:cafe:1::2" in g["ipv6"], g
    assert {"dhcp", "nachbar", "statisch"} <= set(g["sources"]), g
    assert g["lastSeen"] == now and g["vendor"] == "lokal verwaltet", g

    p = rows["10.8.0.176"]
    assert p["online"] and p["hostname"] == "p53", p
    assert "dhcp" not in p["sources"] and "sweep" in p["sources"], p

    d = rows["10.8.0.198"]
    assert not d["online"] and d["hostname"] == "drucker" and d["lastSeen"] is None, d
    assert "fd00:cafe:1::198" in d["ipv6"], d

    s = rows["10.8.0.50"]
    assert s["online"] and s["openPorts"] == [22] and s["mac"] is None, s

    assert "10.8.0.99" not in rows and "10.8.0.77" not in rows, rows
    assert len(rows) == 4, rows
    print("netwatch selftest: OK")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="LAN inventory: active/reachable IPs (sweep + neigh + DHCP leases)")
    ap.add_argument("--listen", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8911)
    ap.add_argument("--interface", default="", help="limit neighbor table to this dev (e.g. br0)")
    ap.add_argument("--subnet", action="append", default=["10.8.0.0/24"], help="sweep subnet (repeatable)")
    ap.add_argument("--probe-ports", default="22,80,443")
    ap.add_argument("--leases", default="/var/lib/dnsmasq/dnsmasq.leases")
    ap.add_argument("--known-hosts", default="", help="JSON file: name -> IPv4 (static inventory)")
    ap.add_argument("--ula-prefix", default="", help='e.g. "fd00:cafe:1::" mirrors static IPv4 last octet')
    ap.add_argument("--interval", type=int, default=60, help="scan interval in seconds (server mode)")
    ap.add_argument("--no-sweep", action="store_true", help="skip active sweep (neigh/leases/static only)")
    ap.add_argument("--no-rdns", action="store_true", help="skip reverse DNS for unnamed hosts")
    ap.add_argument("--once", action="store_true", help="single scan, print table, exit")
    ap.add_argument("--json", action="store_true", help="with --once: JSON output")
    ap.add_argument("--selftest", action="store_true", help="run offline merge-logic tests and exit")
    args = ap.parse_args()

    if args.selftest:
        return selftest()

    scanner = Scanner(args)
    if args.once:
        scanner.scan_once()
        with scanner.lock:
            rows = scanner.store.snapshot()
        if args.json:
            print(json.dumps({"hosts": rows}, indent=2))
        else:
            print_table(rows)
        return 1 if scanner.last_error else 0

    threading.Thread(target=scanner.loop, args=(args.interval,), daemon=True).start()
    server = ThreadingHTTPServer((args.listen, args.port), make_handler(scanner))
    print(f"netwatch: listening on http://{args.listen}:{args.port}/ (interval {args.interval}s)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
