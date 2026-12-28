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
                    SSE live stream at /api/events (snapshot after
                    every scan + router tick between scans),
                    POST /api/scan triggers an immediate rescan.
                    Put Caddy + ldap-guard in front (see mireo Caddy).
  --once            one scan, print a table (--json for JSON), exit.
  --selftest        offline unit test of the merge logic (fixtures).
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import os
import queue
import re
import socket
import subprocess
import sys
import threading
import time
from collections import deque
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


def parse_proc_net_dev(text: str) -> dict:
    """{dev: (rx_bytes, tx_bytes)} from /proc/net/dev."""
    out = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        dev, rest = line.split(":", 1)
        parts = rest.split()
        if len(parts) < 9:
            continue
        try:
            out[dev.strip()] = (int(parts[0]), int(parts[8]))
        except ValueError:
            continue
    return out


def parse_meminfo(text: str) -> tuple:
    """(total_kB, available_kB); available falls back to MemFree."""
    total = avail = free = 0
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        try:
            value = int(parts[1])
        except ValueError:
            continue
        if parts[0] == "MemTotal:":
            total = value
        elif parts[0] == "MemAvailable:":
            avail = value
        elif parts[0] == "MemFree:":
            free = value
    return total, avail or free


def parse_default_route(text: str):
    """(gateway, dev) from `ip route show default`, else (None, None)."""
    for line in text.splitlines():
        if not line.startswith("default"):
            continue
        parts = line.split()
        gateway = parts[2] if len(parts) > 2 and parts[1] == "via" else None
        dev = parts[parts.index("dev") + 1] if "dev" in parts and parts.index("dev") + 1 < len(parts) else None
        return gateway, dev
    return None, None


def parse_ip_addr_json(entries: list) -> dict:
    """{dev: [global, non-loopback IPs]} from `ip -json addr show`."""
    out = {}
    for e in entries:
        dev = e.get("ifname", "")
        ips = []
        for info in e.get("addr_info") or []:
            ip = info.get("local", "")
            if info.get("scope") == "global" and ip and _visible_ip(ip):
                ips.append(ip)
        if dev and ips:
            out[dev] = sorted(set(ips), key=ip_sort_key)
    return out


def compute_rates(prev, cur: dict, now: int) -> dict:
    """{dev: (rx_Bps, tx_Bps)} between (ts, counters) snapshots."""
    if not prev:
        return {dev: (0, 0) for dev in cur}
    prev_ts, prev_cur = prev
    dt = now - prev_ts
    rates = {}
    for dev, (rx, tx) in cur.items():
        if dev in prev_cur and dt > 0:
            prx, ptx = prev_cur[dev]
            rates[dev] = (max(0, rx - prx) // dt, max(0, tx - ptx) // dt)
        else:
            rates[dev] = (0, 0)
    return rates


def collect_router_info(prev_counters, now: int):
    """Router snapshot for the dashboard; defensive (missing data = zeros)."""
    def read_text(path):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                return f.read()
        except OSError:
            return ""

    def run_text(cmd):
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=5, check=False)
            return r.stdout if r.returncode == 0 else ""
        except (OSError, subprocess.TimeoutExpired):
            return ""

    counters = parse_proc_net_dev(read_text("/proc/net/dev"))
    rates = compute_rates(prev_counters, counters, now)
    gateway, wan_dev = parse_default_route(run_text(["ip", "route", "show", "default"]))
    addr_text = run_text(["ip", "-json", "addr", "show"])
    try:
        addrs = parse_ip_addr_json(json.loads(addr_text)) if addr_text else {}
    except (ValueError, TypeError):
        addrs = {}

    total_kb, avail_kb = parse_meminfo(read_text("/proc/meminfo"))
    try:
        uptime = float(read_text("/proc/uptime").split()[0])
    except (IndexError, ValueError):
        uptime = 0.0
    try:
        load = [round(x, 2) for x in os.getloadavg()]
    except (OSError, AttributeError):
        load = [0.0, 0.0, 0.0]

    interfaces = {}
    for dev in dict.fromkeys([d for d in ("br0", wan_dev) if d]):
        if dev not in counters:
            continue
        rx, tx = counters[dev]
        rx_bps, tx_bps = rates.get(dev, (0, 0))
        interfaces[dev] = {
            "rxBytes": rx,
            "txBytes": tx,
            "rxBps": rx_bps,
            "txBps": tx_bps,
            "addrs": addrs.get(dev, []),
        }

    router = {
        "hostname": socket.gethostname(),
        "cpuCount": os.cpu_count() or 1,
        "uptimeSec": int(uptime),
        "load": load,
        "memTotalKb": total_kb,
        "memAvailableKb": avail_kb,
        "memUsedPct": round(100.0 * (total_kb - avail_kb) / total_kb, 1) if total_kb else 0.0,
        "gateway": gateway,
        "wanDev": wan_dev,
        "interfaces": interfaces,
    }
    return router, (now, counters)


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
        self.router_info = None
        self._prev_counters = None
        self.traffic_history = deque(maxlen=120)
        self.subscribers = []  # SSE queues (see subscribe/_publish)
        self._subs_lock = threading.Lock()

    # --- SSE live updates -------------------------------------------------
    def subscribe(self):
        q = queue.Queue(maxsize=8)
        with self._subs_lock:
            self.subscribers.append(q)
        return q

    def unsubscribe(self, q):
        with self._subs_lock:
            if q in self.subscribers:
                self.subscribers.remove(q)

    def _publish(self, payload):
        with self._subs_lock:
            subs = list(self.subscribers)
        for q in subs:
            try:
                q.put_nowait(payload)
            except queue.Full:
                try:  # slow consumer: drop the oldest snapshot
                    q.get_nowait()
                    q.put_nowait(payload)
                except (queue.Empty, queue.Full):
                    pass

    def payload(self):
        with self.lock:
            hosts = self.store.snapshot()
        return {
            "generatedAt": int(time.time()),
            "scanning": self.scanning.is_set(),
            "lastScanAt": self.last_scan_at,
            "scanCount": self.scan_count,
            "lastError": self.last_error,
            "router": self.router_snapshot(),
            "hosts": hosts,
        }

    def _publish_snapshot(self):
        try:
            self._publish(self.payload())
        except Exception:  # noqa: BLE001 - subscribers must not kill scans
            pass

    def _update_router(self, now: int):
        try:
            router, counters = collect_router_info(self._prev_counters, now)
        except Exception as e:  # noqa: BLE001 - dashboard extras must not kill scans
            print(f"netwatch: router info failed: {e}", file=sys.stderr)
            return
        self._prev_counters = counters
        wan = router["interfaces"].get(router["wanDev"] or "", {})
        with self.lock:
            self.router_info = router
            self.traffic_history.append(
                {"t": now, "rx": wan.get("rxBps", 0), "tx": wan.get("txBps", 0)}
            )

    def router_snapshot(self):
        with self.lock:
            router = dict(self.router_info) if self.router_info else None
            history = list(self.traffic_history)
        if router is not None:
            router["trafficHistory"] = history
        return router

    def scan_once(self):
        if self.scanning.is_set():
            return False
        self.scanning.set()
        self._publish_snapshot()  # let the UI show the busy state now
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
            self._update_router(int(time.time()))
            self.last_scan_at = now
            self.scan_count += 1
            self.last_error = None
            self._publish_snapshot()
            return True
        except Exception as e:  # noqa: BLE001 - keep the server alive on scan failures
            self.last_error = str(e)
            print(f"netwatch: scan failed: {e}", file=sys.stderr)
            self._publish_snapshot()
            return False
        finally:
            self.scanning.clear()

    def loop(self, interval):
        while True:
            self.scan_once()
            # Live router ticks between scans so traffic/load/mem in
            # the UI move continuously instead of jumping once a minute.
            deadline = time.time() + max(5, interval)
            while True:
                remaining = deadline - time.time()
                if remaining <= 0:
                    break
                time.sleep(min(5, remaining))
                if time.time() < deadline and not self.scanning.is_set():
                    self._update_router(int(time.time()))
                    self._publish_snapshot()


INDEX_HTML = """<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>mireo · Router</title>
<style>
  :root {
    color-scheme: dark light;
    --bg: #171321; --bg2: #221a33; --card: #251e38; --card2: #2c2444;
    --text: #f3eefc; --muted: #a79fc0; --border: #ffffff14;
    --pink: #ff8fab; --mint: #7ee2a0; --lav: #b39dff; --peach: #ffb38a; --sky: #8fd0ff;
    --shadow: 0 12px 32px #00000055;
    --radius: 22px;
  }
  @media (prefers-color-scheme: light) {
    :root {
      --bg: #f6f0fa; --bg2: #fff5f8; --card: #ffffff; --card2: #f3ecfc;
      --text: #3d3358; --muted: #8b81a8; --border: #3d33581f;
      --shadow: 0 12px 32px #b39dff33;
    }
  }
  * { box-sizing: border-box; }
  body {
    margin: 0; color: var(--text);
    font-family: ui-rounded, "SF Pro Rounded", Nunito, "Segoe UI", system-ui, sans-serif;
    background: linear-gradient(145deg, var(--bg), var(--bg2));
    min-height: 100vh;
  }
  .wrap { max-width: 1120px; margin: 0 auto; padding: 20px 18px 40px; }
  header.top { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
  .hello h1 { margin: 0; font-size: 1.55rem; letter-spacing: .01em; }
  .hello p { margin: .15rem 0 0; color: var(--muted); font-size: .92rem; }
  .clock { text-align: right; color: var(--muted); font-size: .9rem; }
  .clock b { display: block; font-size: 1.3rem; color: var(--text); font-variant-numeric: tabular-nums; }
  .pill {
    display: inline-flex; align-items: center; gap: .45rem;
    background: var(--card); border: 1px solid var(--border); border-radius: 999px;
    padding: .35rem .85rem; font-size: .85rem; box-shadow: var(--shadow);
  }
  .pill .dot { width: .6rem; height: .6rem; border-radius: 50%; background: var(--mint); box-shadow: 0 0 10px var(--mint); animation: pulse 2.2s infinite; }
  .pill.busy .dot { background: var(--peach); box-shadow: 0 0 10px var(--peach); }
  @keyframes pulse { 0%,100% { opacity: 1; } 50% { opacity: .35; } }

  .hero {
    margin-top: 18px; background: var(--card); border: 1px solid var(--border);
    border-radius: var(--radius); box-shadow: var(--shadow);
    display: grid; grid-template-columns: 300px 1fr; gap: 8px; padding: 18px 24px; align-items: center;
  }
  @media (max-width: 760px) { .hero { grid-template-columns: 1fr; justify-items: center; } }
  .router-svg { width: 280px; max-width: 100%; height: auto; }
  .arc { fill: none; stroke-width: 5; stroke-linecap: round; opacity: .25; animation: arcPulse 2.4s infinite; }
  .arc.a1 { stroke: var(--pink); } .arc.a2 { stroke: var(--lav); animation-delay: .25s; } .arc.a3 { stroke: var(--sky); animation-delay: .5s; }
  @keyframes arcPulse { 0%,100% { opacity: .18; } 50% { opacity: .95; } }
  .scanning .arc { animation-duration: .7s; }
  .led { animation: pulse 2.2s infinite; }
  .led.l2 { animation-delay: .5s; } .led.l3 { animation-delay: 1s; }
  .scanning .led { animation-duration: .6s; }
  .hero-stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 14px; width: 100%; }
  .stat { background: var(--card2); border: 1px solid var(--border); border-radius: 18px; padding: 12px 16px; }
  .stat .label { color: var(--muted); font-size: .8rem; display: flex; align-items: center; gap: .4rem; }
  .stat .value { font-size: 1.5rem; font-weight: 800; margin-top: .15rem; font-variant-numeric: tabular-nums; }
  .stat .sub { color: var(--muted); font-size: .82rem; margin-top: .1rem; }
  .bar { height: 10px; border-radius: 999px; background: #00000030; margin-top: .55rem; overflow: hidden; }
  .bar > div { height: 100%; border-radius: 999px; background: linear-gradient(90deg, var(--lav), var(--pink)); transition: width .6s ease; }
  .bar.mint > div { background: linear-gradient(90deg, var(--mint), var(--sky)); }

  .grid { display: grid; grid-template-columns: 1.15fr .85fr; gap: 18px; margin-top: 18px; }
  @media (max-width: 900px) { .grid { grid-template-columns: 1fr; } }
  .card { background: var(--card); border: 1px solid var(--border); border-radius: var(--radius); box-shadow: var(--shadow); padding: 18px 20px; }
  .card h2 { margin: 0 0 4px; font-size: 1.08rem; display: flex; align-items: center; gap: .5rem; }
  .card .hint { color: var(--muted); font-size: .85rem; margin: 0 0 12px; }
  .traffic-nums { display: flex; gap: 22px; flex-wrap: wrap; margin: .4rem 0 .2rem; font-variant-numeric: tabular-nums; }
  .traffic-nums .k { color: var(--muted); font-size: .8rem; }
  .traffic-nums .v { font-size: 1.15rem; font-weight: 800; }
  .down { color: var(--mint); } .up { color: var(--pink); }
  canvas#spark { width: 100%; height: 110px; display: block; margin-top: 8px; }
  .kv { display: grid; grid-template-columns: auto 1fr; gap: .3rem 1rem; font-size: .92rem; margin-top: 10px; }
  .kv dt { color: var(--muted); } .kv dd { margin: 0; text-align: right; font-variant-numeric: tabular-nums; word-break: break-all; }
  .mono { font-family: ui-monospace, "JetBrains Mono", monospace; font-size: .86rem; }

  .devices-head { display: flex; flex-wrap: wrap; gap: .7rem; align-items: center; margin-top: 22px; }
  .devices-head h2 { margin: 0; font-size: 1.2rem; }
  input[type=search] {
    flex: 1 1 220px; background: var(--card); color: var(--text); border: 1px solid var(--border);
    border-radius: 999px; padding: .55rem 1rem; font: inherit; box-shadow: var(--shadow); outline: none;
  }
  input[type=search]:focus { border-color: var(--pink); }
  .switch { display: inline-flex; align-items: center; gap: .5rem; font-size: .9rem; cursor: pointer; }
  .switch input { appearance: none; width: 44px; height: 24px; border-radius: 999px; background: #88888855; position: relative; cursor: pointer; transition: background .2s; margin: 0; }
  .switch input::after { content: ""; position: absolute; top: 3px; left: 3px; width: 18px; height: 18px; border-radius: 50%; background: #fff; transition: left .2s; }
  .switch input:checked { background: var(--pink); }
  .switch input:checked::after { left: 23px; }
  button.rescan {
    background: linear-gradient(90deg, var(--pink), var(--lav)); color: #231631; border: none; font: inherit; font-weight: 700;
    border-radius: 999px; padding: .55rem 1.15rem; cursor: pointer; box-shadow: var(--shadow);
  }
  button.rescan:disabled { opacity: .55; cursor: wait; }

  .tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(242px, 1fr)); gap: 14px; margin-top: 16px; }
  .tile {
    background: var(--card); border: 1px solid var(--border); border-radius: 20px; box-shadow: var(--shadow);
    padding: 14px 16px; display: flex; flex-direction: column; gap: .3rem;
  }
  .tile.offline { opacity: .55; filter: saturate(.4); }
  .tile .row1 { display: flex; align-items: center; gap: .7rem; }
  .avatar {
    width: 44px; height: 44px; border-radius: 50%; flex: none; display: grid; place-items: center;
    font-weight: 800; font-size: 1.05rem; color: #2b2135;
  }
  .tile .name { font-weight: 700; overflow-wrap: anywhere; }
  .tile .status { margin-left: auto; font-size: .78rem; color: var(--muted); display: inline-flex; align-items: center; gap: .35rem; white-space: nowrap; }
  .tile .status .dot { width: .55rem; height: .55rem; border-radius: 50%; background: #888; }
  .tile.on .status .dot { background: var(--mint); box-shadow: 0 0 8px var(--mint); }
  .tile .vendor { color: var(--muted); font-size: .82rem; }
  .badge { display: inline-block; background: var(--card2); border: 1px solid var(--border); color: var(--sky); border-radius: 999px; padding: .05rem .55rem; margin: .15rem .2rem 0 0; font-size: .75rem; }
  .badge.port { color: var(--peach); }
  .tile .meta { color: var(--muted); font-size: .8rem; margin-top: auto; }
  #err { color: var(--pink); min-height: 1.2em; margin: .4rem 0 0; }
  footer { color: var(--muted); font-size: .85rem; margin-top: 20px; text-align: center; }
  @media (prefers-reduced-motion: reduce) { * { animation: none !important; transition: none !important; } }
</style>
</head>
<body>
<div class="wrap">
  <header class="top">
    <div class="hello">
      <h1 id="hello-title">Hallo, daheim! 👋</h1>
      <p id="hello-sub">Dein Router mireo · LAN br0 · alle Geräte im Überblick</p>
    </div>
    <div>
      <span class="pill" id="state-pill"><span class="dot"></span><span id="scan-state">bereit</span></span>
      <div class="clock"><b id="clock">--:--:--</b><span id="last-scan">noch kein Scan</span></div>
    </div>
  </header>

  <section class="hero" id="hero">
    <svg class="router-svg" viewBox="0 0 280 170" role="img" aria-label="mireo Router">
      <path class="arc a3" d="M95 38 A 55 55 0 0 1 185 38" />
      <path class="arc a2" d="M108 52 A 38 38 0 0 1 172 52" />
      <path class="arc a1" d="M121 66 A 21 21 0 0 1 159 66" />
      <line x1="45" y1="95" x2="22" y2="30" stroke="var(--lav)" stroke-width="7" stroke-linecap="round" />
      <circle cx="20" cy="26" r="8" fill="var(--pink)" />
      <line x1="235" y1="95" x2="258" y2="30" stroke="var(--lav)" stroke-width="7" stroke-linecap="round" />
      <circle cx="260" cy="26" r="8" fill="var(--pink)" />
      <rect x="25" y="88" width="230" height="62" rx="22" fill="var(--card2)" stroke="var(--border)" stroke-width="2" />
      <circle cx="105" cy="112" r="6" fill="var(--mint)" />
      <circle cx="175" cy="112" r="6" fill="var(--mint)" />
      <path d="M122 122 Q 140 136 158 122" fill="none" stroke="var(--text)" stroke-width="4" stroke-linecap="round" />
      <circle class="led" cx="60" cy="138" r="5" fill="var(--mint)" />
      <circle class="led l2" cx="140" cy="138" r="5" fill="var(--lav)" />
      <circle class="led l3" cx="220" cy="138" r="5" fill="var(--sky)" />
    </svg>
    <div class="hero-stats">
      <div class="stat">
        <div class="label">💡 Geräte online</div>
        <div class="value" id="stat-online">–</div>
        <div class="sub" id="stat-known">bekannt: –</div>
      </div>
      <div class="stat">
        <div class="label">🌍 WAN-IP</div>
        <div class="value mono" id="stat-wanip" style="font-size:1.15rem">–</div>
        <div class="sub" id="stat-gateway">Gateway: –</div>
      </div>
      <div class="stat">
        <div class="label">⏰ Uptime</div>
        <div class="value" id="stat-uptime" style="font-size:1.3rem">–</div>
        <div class="sub" id="stat-uptime-sub">seit Boot</div>
      </div>
      <div class="stat">
        <div class="label">🧠 Speicher</div>
        <div class="value" id="stat-mem">–</div>
        <div class="bar mint"><div id="mem-bar" style="width:0%"></div></div>
        <div class="sub" id="stat-mem-sub">–</div>
      </div>
      <div class="stat">
        <div class="label">⚡ CPU-Last</div>
        <div class="value" id="stat-load">–</div>
        <div class="bar"><div id="load-bar" style="width:0%"></div></div>
        <div class="sub" id="stat-load-sub">1 / 5 / 15 Min</div>
      </div>
    </div>
  </section>

  <div class="grid">
    <section class="card">
      <h2>📈 Internet-Verkehr</h2>
      <p class="hint">Live am WAN-Anschluss — runter in Mint, hoch in Rosa.</p>
      <div class="traffic-nums">
        <div><div class="k">↓ Download</div><div class="v down" id="wan-rx">–</div></div>
        <div><div class="k">↑ Upload</div><div class="v up" id="wan-tx">–</div></div>
        <div><div class="k">Σ gesamt</div><div class="v" id="wan-total">–</div></div>
      </div>
      <canvas id="spark" width="600" height="110"></canvas>
    </section>
    <section class="card">
      <h2>🔌 Anschlüsse</h2>
      <p class="hint">So hängt mireo im Netz.</p>
      <dl class="kv">
        <dt>Hostname</dt><dd id="kv-host">–</dd>
        <dt>WAN</dt><dd class="mono" id="kv-wan">–</dd>
        <dt>Gateway</dt><dd class="mono" id="kv-gw">–</dd>
        <dt>LAN (br0)</dt><dd class="mono" id="kv-lan">–</dd>
        <dt>LAN ↓ / ↑</dt><dd id="kv-lan-rate">–</dd>
        <dt>DNS (LAN)</dt><dd class="mono">10.8.0.30 · 10.8.0.1</dd>
      </dl>
    </section>
  </div>

  <div class="devices-head">
    <h2>🏠 Geräte im Netz</h2>
    <input type="search" id="q" placeholder="Gerät, IP oder MAC suchen …" autocomplete="off">
    <label class="switch"><input type="checkbox" id="only-online"> Nur online</label>
    <label class="switch"><input type="checkbox" id="show-offline" checked> Auch offline zeigen</label>
    <button class="rescan" id="rescan" type="button">↻ Jetzt scannen</button>
  </div>
  <p id="err"></p>
  <div class="tiles" id="tiles"></div>

  <footer>netwatch · Sweep (Ping/TCP) + Nachbartabelle + DHCP-Leases + statische Inventory · mireo dankt fürs Vorbeischauen 💜</footer>
</div>
<script>
"use strict";
const $ = id => document.getElementById(id);
const fmtInt = n => Math.round(n).toLocaleString("de-DE");
function fmtBytes(n) {
  if (n == null) return "–";
  const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
  while (n >= 1000 && i < u.length - 1) { n /= 1000; i++; }
  return n.toLocaleString("de-DE", {maximumFractionDigits: i ? 1 : 0}) + " " + u[i];
}
const fmtRate = n => n == null ? "–" : fmtBytes(n) + "/s";
function fmtUptime(sec) {
  if (sec == null) return "–";
  const d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60);
  if (d) return d + " Tg " + h + " Std";
  if (h) return h + " Std " + m + " Min";
  return m + " Min";
}
function relTime(ts) {
  if (ts == null) return "nie";
  const s = Math.max(0, Math.floor(Date.now() / 1000) - ts);
  if (s < 60) return "vor " + s + " s";
  if (s < 3600) return "vor " + Math.floor(s / 60) + " Min";
  if (s < 86400) return "vor " + Math.floor(s / 3600) + " Std";
  return "vor " + Math.floor(s / 86400) + " Tagen";
}
const fmtClock = ts => ts == null ? "–" : new Date(ts * 1000).toLocaleTimeString("de-DE", {hour: "2-digit", minute: "2-digit"});
function el(tag, cls, text) {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (text != null) n.textContent = text;
  return n;
}
function hueFor(key) {
  let h = 0;
  for (const c of String(key)) h = (h * 31 + c.charCodeAt(0)) % 360;
  return h;
}
function drawSpark(history) {
  const cv = $("spark");
  const dpr = window.devicePixelRatio || 1;
  const w = cv.clientWidth || 600, hgt = 110;
  if (cv.width !== w * dpr) { cv.width = w * dpr; cv.height = hgt * dpr; }
  const ctx = cv.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, w, hgt);
  if (!history || history.length < 2) return;
  const max = Math.max(...history.map(p => Math.max(p.rx, p.tx)), 1);
  const plot = (key, color) => {
    ctx.beginPath();
    history.forEach((p, i) => {
      const x = i / (history.length - 1) * (w - 8) + 4;
      const y = hgt - 6 - (p[key] / max) * (hgt - 18);
      i ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
    });
    ctx.strokeStyle = color; ctx.lineWidth = 2.5; ctx.lineJoin = "round"; ctx.stroke();
    ctx.lineTo(w - 4, hgt - 4); ctx.lineTo(4, hgt - 4); ctx.closePath();
    ctx.fillStyle = color + "2e"; ctx.fill();
  };
  plot("tx", getComputedStyle(document.documentElement).getPropertyValue("--pink").trim() || "#ff8fab");
  plot("rx", getComputedStyle(document.documentElement).getPropertyValue("--mint").trim() || "#7ee2a0");
}
function renderRouter(r) {
  if (!r) return;
  const wan = r.wanDev ? (r.interfaces || {})[r.wanDev] : null;
  const lan = (r.interfaces || {}).br0 || null;
  $("hello-sub").textContent = "Dein Router " + (r.hostname || "mireo") + " · LAN br0 · alle Geräte im Überblick";
  $("stat-wanip").textContent = wan && wan.addrs.length ? wan.addrs[0] : "–";
  $("stat-gateway").textContent = "Gateway: " + (r.gateway || "–");
  $("stat-uptime").textContent = fmtUptime(r.uptimeSec);
  $("stat-mem").textContent = r.memUsedPct != null ? r.memUsedPct.toLocaleString("de-DE", {maximumFractionDigits: 0}) + " %" : "–";
  $("mem-bar").style.width = Math.min(100, r.memUsedPct || 0) + "%";
  $("stat-mem-sub").textContent = fmtBytes((r.memAvailableKb || 0) * 1024) + " frei von " + fmtBytes((r.memTotalKb || 0) * 1024);
  const cores = Math.max(1, r.cpuCount || 1);
  $("stat-load").textContent = (r.load && r.load[0] != null) ? r.load[0].toLocaleString("de-DE") : "–";
  $("load-bar").style.width = Math.min(100, ((r.load || [0])[0] / cores) * 100) + "%";
  $("stat-load-sub").textContent = (r.load || []).map(x => x.toLocaleString("de-DE")).join(" / ") + " · 1/5/15 Min";
  if (wan) {
    $("wan-rx").textContent = fmtRate(wan.rxBps);
    $("wan-tx").textContent = fmtRate(wan.txBps);
    $("wan-total").textContent = fmtBytes((wan.rxBytes || 0) + (wan.txBytes || 0));
  }
  drawSpark(r.trafficHistory);
  $("kv-host").textContent = r.hostname || "–";
  $("kv-wan").textContent = r.wanDev ? r.wanDev + (wan && wan.addrs.length ? " · " + wan.addrs.join(", ") : "") : "–";
  $("kv-gw").textContent = r.gateway || "–";
  $("kv-lan").textContent = lan ? lan.addrs.join(", ") : "–";
  $("kv-lan-rate").textContent = lan ? "↓ " + fmtRate(lan.rxBps) + " · ↑ " + fmtRate(lan.txBps) : "–";
}
function renderDevices(hosts) {
  const q = $("q").value.trim().toLowerCase();
  const onlyOnline = $("only-online").checked;
  const showOffline = $("show-offline").checked;
  const box = $("tiles");
  box.replaceChildren();
  for (const h of hosts) {
    if (onlyOnline && !h.online) continue;
    if (!showOffline && !h.online) continue;
    const hay = [h.hostname || "", h.mac || "", ...(h.ipv4 || []), ...(h.ipv6 || [])].join(" ").toLowerCase();
    if (q && !hay.includes(q)) continue;
    const name = h.hostname || (h.ipv4 && h.ipv4[0]) || "Unbekannt";
    const tile = el("div", "tile" + (h.online ? " on" : " offline"));
    const row = el("div", "row1");
    const av = el("div", "avatar", name.trim().charAt(0).toUpperCase() || "?");
    av.style.background = "hsl(" + hueFor(h.mac || name) + " 75% 72%)";
    row.appendChild(av);
    row.appendChild(el("div", "name", name));
    const st = el("span", "status");
    st.appendChild(el("span", "dot"));
    st.appendChild(el("span", null, h.online ? "online" : "offline"));
    row.appendChild(st);
    tile.appendChild(row);
    const ips = el("div", "mono", (h.ipv4 || []).join("  "));
    for (const ip6 of h.ipv6 || []) ips.appendChild(el("div", null, ip6));
    tile.appendChild(ips);
    tile.appendChild(el("div", "vendor", [h.vendor, h.mac].filter(Boolean).join(" · ") || "—"));
    const badges = el("div");
    for (const s of h.sources || []) badges.appendChild(el("span", "badge", s));
    if (h.neighState) badges.appendChild(el("span", "badge", h.neighState.toLowerCase()));
    for (const p of h.openPorts || []) badges.appendChild(el("span", "badge port", ":" + p));
    tile.appendChild(badges);
    let lease = "—";
    if (h.leaseExpires === 0) lease = "Lease unbefristet";
    else if (h.leaseExpires != null && h.leaseExpires * 1000 < Date.now()) lease = "Lease abgelaufen " + fmtClock(h.leaseExpires);
    else if (h.leaseExpires != null) lease = "Lease bis " + fmtClock(h.leaseExpires);
    tile.appendChild(el("div", "meta", lease + " · gesehen: " + relTime(h.lastSeen)));
    box.appendChild(tile);
  }
  if (!box.children.length) box.appendChild(el("p", null, "Keine Geräte passen zur Auswahl. 🔍"));
}
let lastData = null;
function render(data) {
  lastData = data;
  const hosts = data.hosts || [];
  $("stat-online").textContent = hosts.filter(h => h.online).length;
  $("stat-known").textContent = "bekannt: " + hosts.length;
  $("last-scan").textContent = data.lastScanAt
    ? "letzter Scan " + new Date(data.lastScanAt * 1000).toLocaleTimeString("de-DE")
    : "noch kein Scan";
  $("scan-state").textContent = data.scanning ? "mireo scannt …" : "alles ruhig";
  $("state-pill").classList.toggle("busy", !!data.scanning);
  $("hero").classList.toggle("scanning", !!data.scanning);
  $("rescan").disabled = !!data.scanning;
  $("err").textContent = data.lastError || "";
  renderRouter(data.router);
  renderDevices(hosts);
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
function tickClock() {
  $("clock").textContent = new Date().toLocaleTimeString("de-DE");
}
$("rescan").addEventListener("click", async () => {
  $("rescan").disabled = true;
  try { await fetch("/api/scan", {method: "POST"}); } catch (e) { /* refresh zeigt Fehler */ }
  setTimeout(refresh, 800);
});
for (const id of ["q", "only-online", "show-offline"])
  $(id).addEventListener("input", () => { if (lastData) render(lastData); else refresh(); });
window.addEventListener("resize", () => { if (lastData) render(lastData); });
tickClock(); setInterval(tickClock, 1000);
refresh();
// Live updates via SSE; fall back to 5s polling if the stream fails.
let pollTimer = null;
function startPolling() { if (!pollTimer) pollTimer = setInterval(refresh, 5000); }
try {
  const es = new EventSource("/api/events");
  es.onmessage = ev => { try { render(JSON.parse(ev.data)); } catch (e) { /* ignore */ } };
  es.onerror = () => startPolling();
} catch (e) { startPolling(); }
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

        def _send_event(self, payload):
            self.wfile.write(f"data: {json.dumps(payload)}\n\n".encode("utf-8"))
            self.wfile.flush()

        def _events(self):
            q = scanner.subscribe()
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "keep-alive")
            self.end_headers()
            try:
                self._send_event(scanner.payload())
                while True:
                    try:
                        payload = q.get(timeout=15)
                    except queue.Empty:
                        self.wfile.write(b": hb\n\n")
                        self.wfile.flush()
                        continue
                    self._send_event(payload)
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass  # client went away
            finally:
                scanner.unsubscribe(q)

        def do_GET(self):  # http.server naming
            if self.path == "/":
                self._send(200, INDEX_HTML, "text/html; charset=utf-8")
            elif self.path == "/api/hosts":
                self._send(200, json.dumps(scanner.payload()), "application/json")
            elif self.path == "/api/events":
                self._events()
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

    # --- router info parsers (dashboard) ---
    devs = parse_proc_net_dev(
        "Inter-|   Receive                                                |  Transmit\n"
        " face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n"
        "    br0: 123456 100 0 0 0 0 0 0 654321 100 0 0 0 0 0 0\n"
        " enp4s0: 999 1 0 0 0 0 0 0 111 1 0 0 0 0 0 0\n"
    )
    assert devs == {"br0": (123456, 654321), "enp4s0": (999, 111)}, devs
    rates = compute_rates((100, {"br0": (0, 0)}), {"br0": (10000, 5000)}, 110)
    assert rates == {"br0": (1000, 500)}, rates
    assert compute_rates(None, {"br0": (5, 5)}, 100) == {"br0": (0, 0)}
    assert parse_default_route("default via 192.168.178.1 dev enp4s0 proto dhcp metric 100\n") == (
        "192.168.178.1",
        "enp4s0",
    )
    assert parse_default_route("") == (None, None)
    assert parse_meminfo("MemTotal:       1000 kB\nMemFree:         100 kB\nMemAvailable:    250 kB\n") == (1000, 250)
    assert parse_meminfo("MemTotal:       1000 kB\nMemFree:         100 kB\n") == (1000, 100)
    assert parse_ip_addr_json(
        [
            {
                "ifname": "br0",
                "addr_info": [
                    {"family": "inet", "local": "10.8.0.1", "scope": "global"},
                    {"family": "inet6", "local": "fd00:cafe:1::1", "scope": "global"},
                    {"family": "inet6", "local": "::1", "scope": "host"},
                ],
            }
        ]
    ) == {"br0": ["10.8.0.1", "fd00:cafe:1::1"]}

    # --- SSE live updates (subscribe/publish) ---
    class _Args:
        interface = "br0"
        subnet = ["10.8.0.0/24"]
        probe_ports = "22"
        leases = "/nonexistent-lease-file"
        ula_prefix = ""
        no_sweep = True
        no_rdns = True
        known_hosts = ""

    sc = Scanner(_Args())
    q = sc.subscribe()
    sc._publish_snapshot()
    got = q.get(timeout=1)
    assert got["hosts"] == [] and "router" in got and "generatedAt" in got, got
    sc.unsubscribe(q)
    sc._publish_snapshot()  # no subscribers left: must not raise
    assert sc.subscribers == [], sc.subscribers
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
        router = scanner.router_snapshot()
        if args.json:
            print(json.dumps({"router": router, "hosts": rows}, indent=2))
        else:
            if router:
                wan = router["interfaces"].get(router["wanDev"] or "", {})
                wan_ip = (wan.get("addrs") or ["-"])[0]
                online = sum(1 for r in rows if r["online"])
                print(
                    f"{router['hostname']} up {router['uptimeSec'] // 86400}d "
                    f"| WAN {wan_ip} via {router['gateway'] or '-'} "
                    f"| online {online}/{len(rows)}"
                )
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
