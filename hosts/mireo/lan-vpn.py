"""LAN-VPN device switch + dashboard; reachable only via Caddy's SSO vhost.

Per device (keyed by MAC) the operator / the device owner picks:
  * on/off            — route via Mullvad (fail-closed) or direct
  * exit country      — one WireGuard tunnel per country (lan-vpn-exits.nix:
                        nl/de/se), enforced with disjoint fwmarks + nft sets
  * blocker profile   — DNS path: none = Mullvad DNS in the tunnel,
                        adguard = AdGuard Home, strict = AdGuard plus the
                        local bonus blocklist (lan-vpn-blocklist.nix)

Self-service: Caddy + oauth2-proxy forward Remote-User/Remote-Groups and
X-Forwarded-For. A non-admin user only sees and may only switch the
device(s) whose MAC resolves from their own client IP (dnsmasq lease or
kernel neighbor table on br0). Admins (Pocket ID group "admins") manage
every device. Direct unix-socket access (root/local curl only — the
socket is group-caddy 0660) counts as local admin.

State file: one JSON object per line
{"mac":…, "label":…, "exit":…, "blocker":…, "enabled":bool}. Legacy
state that is just a MAC per line still parses (Mullvad on, default
exit, blocker "none") and is migrated on the next write.

Modes: load | unload | serve | selftest
"""

import fcntl
import ipaddress
import json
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
from urllib.parse import parse_qs, urlsplit


def _catalog(env_name, fallback):
    try:
        data = json.loads(os.environ.get(env_name, ""))
    except (TypeError, ValueError):
        data = None
    return data if isinstance(data, list) and data else fallback


EXITS = _catalog(
    "LAN_VPN_EXITS",
    [{"id": "nl", "label": "Niederlande", "city": "Amsterdam", "flag": "🇳🇱",
      "iface": "wg-lan", "dir": "/var/lib/mullvad-lan", "table": 808,
      "mark": "0x01000000", "static": True, "default": True}],
)
BLOCKERS = _catalog(
    "LAN_VPN_BLOCKERS",
    [{"id": "none", "label": "Keine Blocker", "port": 5354},
     {"id": "adguard", "label": "Standard", "port": 5355},
     {"id": "strict", "label": "Strikt", "port": 5356}],
)
EXIT_IDS = [e["id"] for e in EXITS]
BLOCKER_IDS = [b["id"] for b in BLOCKERS]
DEFAULT_EXIT = next((e["id"] for e in EXITS if e.get("default")), EXIT_IDS[0])
DEFAULT_BLOCKER = "none" if "none" in BLOCKER_IDS else BLOCKER_IDS[0]
EXIT_BY_ID = {e["id"]: e for e in EXITS}
BLOCKER_BY_ID = {b["id"]: b for b in BLOCKERS}
EXIT_INDEX = {e["id"]: i for i, e in enumerate(EXITS)}
STATIC_IDS = {e["id"] for e in EXITS if e.get("static")}
# Dynamic exits whose nft set + mark rule have been created in the
# kernel by this process (or probed at startup). set_commands only
# flushes sets that exist; the static ones are created by lan-vpn.nix.
ENSURED_DYNAMIC = set()

STATE = Path(os.environ.get("STATE_DIRECTORY", "/tmp")) / "devices"
ORIGIN = "https://vpn.home.arpa"
WG_BIN = os.environ.get("LAN_VPN_WG", "wg")
WGQ_BIN = os.environ.get("LAN_VPN_WG_QUICK", "wg-quick")
IP_BIN = os.environ.get("LAN_VPN_IP", "ip")
LAN_IFACE = os.environ.get("LAN_VPN_LAN_IFACE", "br0")
SUBNET = os.environ.get("LAN_VPN_SUBNET", "10.8.0.0/24")
CACHE_SEC = 5

OUI_VENDORS = {
    "52:54:00": "QEMU/KVM",
    "b8:27:eb": "Raspberry Pi",
    "dc:a6:32": "Raspberry Pi",
    "00:1b:21": "Intel",
    "00:0d:b9": "Fritz!Box (AVM)",
    "9c:b6:d0": "AVM",
    "cc:67:5f": "AVM",
}


# ---------------------------------------------------------------- MACs/state

def valid_mac(mac):
    return (
        re.fullmatch(r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}", mac)
        and not int(mac[:2], 16) & 1
        and mac != "00:00:00:00:00:00"
    )


def normalize_mac(raw):
    """Accept ':'/'-'/'.' separated or plain 12-hex MACs; return canon or None."""
    if not isinstance(raw, str):
        return None
    compact = re.sub(r"[\s\-.:]", "", raw.strip().lower())
    if not re.fullmatch(r"[0-9a-f]{12}", compact):
        return None
    mac = ":".join(compact[i:i + 2] for i in range(0, 12, 2))
    return mac if valid_mac(mac) else None


def sanitize_label(raw):
    text = re.sub(r"\s+", " ", str(raw or "")).strip()
    text = "".join(c for c in text if c.isprintable())
    return text[:40]


def parse_records(text):
    """State file -> {mac: record}. Legacy lines hold a bare MAC only."""
    records = {}
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        if line.startswith("{"):
            try:
                obj = json.loads(line)
            except ValueError as err:
                raise ValueError(f"Invalid JSON in {STATE}") from err
            mac = normalize_mac(str(obj.get("mac", "")))
            if not mac:
                raise ValueError(f"Invalid MAC in {STATE}")
            exit_id = obj.get("exit") if obj.get("exit") in EXIT_IDS else DEFAULT_EXIT
            blocker = obj.get("blocker") if obj.get("blocker") in BLOCKER_IDS else DEFAULT_BLOCKER
            records[mac] = {
                "mac": mac,
                "label": sanitize_label(obj.get("label", "")),
                "exit": exit_id,
                "blocker": blocker,
                "enabled": bool(obj.get("enabled", True)),
            }
        else:
            mac = normalize_mac(line.split()[0])
            if not mac:
                raise ValueError(f"Invalid MAC in {STATE}")
            records[mac] = {
                "mac": mac, "label": "", "exit": DEFAULT_EXIT,
                "blocker": DEFAULT_BLOCKER, "enabled": True,
            }
    return records


def serialize_records(records):
    lines = []
    for mac in sorted(records):
        r = records[mac]
        lines.append(json.dumps({
            "mac": mac, "label": r["label"], "exit": r["exit"],
            "blocker": r["blocker"], "enabled": r["enabled"],
        }, ensure_ascii=False))
    return "".join(line + "\n" for line in lines)


@contextmanager
def locked():
    with STATE.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def selected():
    if not STATE.exists():
        return {}
    return parse_records(STATE.read_text(errors="replace"))


def persist(records):
    staged = STATE.with_suffix(".new")
    with staged.open("w") as f:
        f.write(serialize_records(records))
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


def set_commands(records):
    """Flush+refill every runtime set from the records (enabled only)."""
    def emit(spec, set_name, macs):
        yield f"flush set {spec} {set_name}\n"
        if macs:
            yield f"add element {spec} {set_name} {{ {', '.join(sorted(macs))} }}\n"

    enabled = {mac: r for mac, r in records.items() if r["enabled"]}
    all_macs = set(enabled)
    for e in EXITS:
        if not e.get("static") and e["id"] not in ENSURED_DYNAMIC:
            continue  # set does not exist in the kernel yet
        macs = {m for m, r in enabled.items() if r["exit"] == e["id"]}
        yield from emit("inet lan_vpn", f"vpn_{e['id']}", macs)
    for b in BLOCKERS:
        macs = {m for m, r in enabled.items() if r["blocker"] == b["id"]}
        yield from emit("inet lan_vpn", f"dns_{b['id']}", macs)
    yield from emit("inet lan_vpn", "vpn_all", all_macs)
    yield from emit("bridge lan_vpn_dns", "vpn_all", all_macs)


# ------------------------------------------------------------ leases / neigh

def parse_leases(text):
    """dnsmasq lease file -> [{mac, ip, name|None, expires}]."""
    out = []
    for line in text.splitlines():
        fields = line.split()
        if len(fields) < 5 or not fields[0].isdecimal():
            continue
        expiry, mac, address, name = int(fields[0]), fields[1].lower(), fields[2], fields[3]
        mac = normalize_mac(mac)
        if mac:
            out.append({"mac": mac, "ip": address,
                        "name": None if name == "*" else name, "expires": expiry})
    return out


def read_leases():
    path = os.environ.get("LAN_VPN_LEASES", "")
    try:
        return parse_leases(Path(path).read_text(errors="replace")) if path else []
    except OSError:
        return []


def active_leases(now=None):
    now = time.time() if now is None else now
    found = {}
    for lease in read_leases():
        if lease["expires"] == 0 or lease["expires"] > now:
            found[lease["mac"]] = lease
    return found


# Note: with an explicit dev filter iproute2 omits "dev <iface>" from
# the output lines — both shapes must parse.
_NEIGH_RE = re.compile(r"^(\S+)(?:\s+dev\s+(\S+))?(?:\s+lladdr\s+(\S+))?(?:\s+.*)?$")


def parse_neigh(text, iface=""):
    """`ip neigh show` -> {ip: mac} for entries carrying an lladdr."""
    out = {}
    for line in text.splitlines():
        m = _NEIGH_RE.match(line.strip())
        if not m:
            continue
        ip, dev, mac = m.groups()
        if (iface and dev and dev != iface) or not mac:
            continue
        mac = normalize_mac(mac)
        if mac:
            out[ip] = mac
    return out


_neigh_cache = (0.0, {})


def read_neigh(force=False):
    global _neigh_cache
    ts, cached = _neigh_cache
    if not force and time.monotonic() - ts < CACHE_SEC:
        return cached
    result = {}
    try:
        r = subprocess.run([IP_BIN, "neigh", "show", "dev", LAN_IFACE],
                           capture_output=True, text=True, timeout=3, check=False)
        if r.returncode == 0:
            result = parse_neigh(r.stdout, LAN_IFACE)
    except (OSError, subprocess.TimeoutExpired):
        pass
    # Cache empty results only briefly: a pre-traffic empty dump must
    # not shadow a device that starts talking seconds later.
    _neigh_cache = (time.monotonic() if result else time.monotonic() - (CACHE_SEC - 1), result)
    return result


def vendor_for(mac):
    if not mac:
        return "unbekannt"
    oui = ":".join(mac.split(":")[:3])
    if oui in OUI_VENDORS:
        return OUI_VENDORS[oui]
    if int(mac[:2], 16) & 0x02:
        return "lokal verwaltet"
    return "unbekannt"


# ------------------------------------------------------------------ tunnels

def parse_wg_dump(text, iface, now=None):
    """`wg show <iface> dump` (tab-separated) -> status dict (pure)."""
    now = time.time() if now is None else now
    status = {"iface": iface, "up": False, "state": "down", "endpoint": None,
              "listenPort": None, "latestHandshake": None,
              "handshakeAgeSec": None, "rxBytes": 0, "txBytes": 0}
    lines = [ln for ln in text.splitlines() if ln.strip()]
    if not lines:
        return status
    head = lines[0].split()
    if len(head) >= 4 and head[2].isdecimal():
        status["listenPort"] = int(head[2])
    best = None
    for line in lines[1:]:
        f = line.split()
        if len(f) < 8:
            continue
        try:
            handshake, rx, tx = int(f[4]), int(f[5]), int(f[6])
        except ValueError:
            continue
        cand = {"endpoint": None if f[2] in ("(none)", "0.0.0.0:0", "[::]:0") else f[2],
                "latestHandshake": handshake or None, "rxBytes": rx, "txBytes": tx}
        if best is None or (cand["latestHandshake"] or 0) >= (best["latestHandshake"] or 0):
            best = cand
    if best:
        status.update(best)
    if status["latestHandshake"]:
        age = max(0, int(now - status["latestHandshake"]))
        status["handshakeAgeSec"] = age
        status["up"] = True
        status["state"] = "up" if age <= 180 else "stale"
    return status


_wg_cache = {}


def tunnel_status(iface):
    ts, cached = _wg_cache.get(iface, (0.0, None))
    if cached is not None and time.monotonic() - ts < CACHE_SEC:
        return cached
    status = {"iface": iface, "up": False, "state": "down", "endpoint": None,
              "listenPort": None, "latestHandshake": None,
              "handshakeAgeSec": None, "rxBytes": 0, "txBytes": 0}
    try:
        r = subprocess.run([WG_BIN, "show", iface, "dump"],
                           capture_output=True, text=True, timeout=3, check=False)
        if r.returncode == 0:
            status = parse_wg_dump(r.stdout, iface)
    except (OSError, subprocess.TimeoutExpired):
        pass
    _wg_cache[iface] = (time.monotonic(), status)
    return status


# ------------------------------------------------- dynamic country tunnels
# Static exits are systemd-managed (wg-quick units from lan-vpn.nix).
# Dynamic exits: the root provisioner (mullvad-wg.nix) pre-generates
# <dir>/wg.conf for every catalog country at boot; this controller
# creates the matching nft set + mark rule + ip rule (fail-closed
# infrastructure) and runs wg-quick up/down on demand. Any number of
# clients can use different countries concurrently.

def _run(cmd, timeout=10, **kw):
    try:
        return subprocess.run(cmd, capture_output=True, text=True,
                              timeout=timeout, check=False, **kw)
    except (OSError, subprocess.TimeoutExpired):
        return None


def _nft_run(script):
    return _run([os.environ.get("LAN_VPN_NFT", "nft"), "-f", "-"], input=script)


def _nft_json(args):
    r = _run([os.environ.get("LAN_VPN_NFT", "nft"), "-j"] + args)
    if not r or r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def probe_sets():
    """Sync ENSURED_DYNAMIC with the sets present in the kernel.

    Needed after lan-vpn-rules reloads (tables recreated by another
    process) and at serve startup (restart case).
    """
    data = _nft_json(["list", "table", "inet", "lan_vpn"])
    if not data:
        return
    found = set()
    for item in data.get("nftables", []):
        s = item.get("set") or {}
        name = s.get("name", "")
        if name.startswith("vpn_") and name[4:] in EXIT_BY_ID and name[4:] not in STATIC_IDS:
            found.add(name[4:])
    ENSURED_DYNAMIC.clear()
    ENSURED_DYNAMIC.update(found)


def _route_rule_handles(set_name):
    data = _nft_json(["list", "chain", "inet", "lan_vpn", "route_lan"])
    if not data:
        return []
    handles = []
    for item in data.get("nftables", []):
        rule = item.get("rule")
        if rule and set_name in json.dumps(rule):
            handles.append(rule.get("handle"))
    return [h for h in handles if h is not None]


def ensure_infra(exit_id):
    """Create nft set + mark rule + ip rule for a dynamic exit.

    Idempotent. Returns False on nft/ip failure (caller aborts the
    change); a missing ip rule would still fail closed via the
    default table, but we treat it as an error to surface it.
    """
    e = EXIT_BY_ID[exit_id]
    if e.get("static"):
        return True
    set_name = f"vpn_{exit_id}"
    _nft_run(f"add set inet lan_vpn {set_name} {{ type ether_addr; }}\n")
    ENSURED_DYNAMIC.add(exit_id)
    for handle in _route_rule_handles(set_name):
        _nft_run(f"delete rule inet lan_vpn route_lan handle {handle}\n")
    r = _nft_run(
        f"add rule inet lan_vpn route_lan iifname \"{LAN_IFACE}\" ether saddr @{set_name} "
        f"ip daddr != {SUBNET} meta mark set meta mark | {e['mark']}\n"
    )
    if not r or r.returncode != 0:
        print(f"lan-vpn: cannot create mark rule for {exit_id}: "
              f"{(r.stderr or '').strip() if r else 'nft failed'}", file=sys.stderr)
        return False
    prio = 11000 + EXIT_INDEX[exit_id]
    r = _run([IP_BIN, "rule", "add", "fwmark", f"{e['mark']}/0xff000000",
              "table", str(e["table"]), "priority", str(prio)])
    if r and r.returncode != 0 and "File exists" not in (r.stderr or ""):
        print(f"lan-vpn: ip rule for {exit_id} failed: {(r.stderr or '').strip()}",
              file=sys.stderr)
        return False
    return True


def _iface_exists(iface):
    return Path(f"/sys/class/net/{iface}").exists()


def ensure_tunnel_up(exit_id):
    """wg-quick up (if needed) + default route in the exit's table."""
    e = EXIT_BY_ID[exit_id]
    if e.get("static"):
        return _iface_exists(e["iface"])
    if not _iface_exists(e["iface"]):
        conf = Path(e["dir"]) / "wg.conf"
        if not conf.exists():
            print(f"lan-vpn: no tunnel config for {exit_id} ({conf} missing; "
                  "provisioner has not run yet?)", file=sys.stderr)
            return False
        r = _run([WGQ_BIN, "up", str(conf)], timeout=60)
        if not r or r.returncode != 0:
            print(f"lan-vpn: wg-quick up {exit_id} failed: "
                  f"{((r.stderr or '') + (r.stdout or '')).strip()[:300] if r else 'wg-quick failed'}",
                  file=sys.stderr)
            return False
        _wg_cache.pop(e["iface"], None)
    r = _run([IP_BIN, "route", "replace", "default", "dev", e["iface"],
              "table", str(e["table"])])
    if r and r.returncode != 0:
        print(f"lan-vpn: route for {exit_id} failed: {(r.stderr or '').strip()}",
              file=sys.stderr)
        return False
    return True


def teardown_tunnel(exit_id):
    """Best-effort wg-quick down + ip rule/route removal (set/rule stay,
    empty, so a re-added device behind a dead tunnel stays fail-closed)."""
    e = EXIT_BY_ID[exit_id]
    if e.get("static"):
        return
    conf = Path(e["dir"]) / "wg.conf"
    if conf.exists() and _iface_exists(e["iface"]):
        _run([WGQ_BIN, "down", str(conf)], timeout=30)
        _wg_cache.pop(e["iface"], None)
    _run([IP_BIN, "route", "flush", "table", str(e["table"])])
    _run([IP_BIN, "rule", "del", "fwmark", f"{e['mark']}/0xff000000",
          "table", str(e["table"])])


def reconcile_tunnels(records, before=None):
    """Ensure infra+tunnel for enabled dynamic exits; tear down unused.

    Infra failures raise (caller is still before persist). Tunnel-up
    failures are logged: marked traffic then hits a routeless table
    and is dropped — fail-closed, and the UI shows the tunnel down.
    """
    used = {r["exit"] for r in records.values() if r["enabled"]}
    for exit_id in sorted(used):
        if exit_id in STATIC_IDS:
            continue
        # Always re-ensure (idempotent): teardown of a previously
        # unused exit removes its ip rule/route, which must come back
        # when a device selects that country again.
        if not ensure_infra(exit_id):
            raise OSError(f"cannot set up routing infrastructure for {exit_id}")
        ensure_tunnel_up(exit_id)
    if before is not None:
        gone = {r["exit"] for r in before.values() if r["enabled"]} - used - STATIC_IDS
        for exit_id in sorted(gone):
            teardown_tunnel(exit_id)


# ----------------------------------------------------------------- identity

def client_ip(headers):
    """Caddy's observed peer: last XFF entry wins (Caddy appends it)."""
    candidates = []
    xff = headers.get("X-Forwarded-For", "")
    if xff:
        candidates = [p.strip() for p in xff.split(",") if p.strip()]
    xri = headers.get("X-Real-IP", "")
    if xri:
        candidates.append(xri.strip())
    for cand in reversed(candidates):
        try:
            ipaddress.ip_address(cand)
            return cand
        except ValueError:
            continue
    return None


def identity(headers):
    user = re.sub(r"[^A-Za-z0-9_.\-@]", "", headers.get("Remote-User", "")).strip()[:64]
    groups = [g for g in re.split(r"[,\s]+", headers.get("Remote-Groups", "")) if g]
    ip = client_ip(headers)
    own = set()
    if ip:
        for lease in read_leases():
            if lease["ip"] == ip and (lease["expires"] == 0 or lease["expires"] > time.time()):
                own.add(lease["mac"])
        mac = read_neigh().get(ip) or read_neigh(force=True).get(ip)
        if mac:
            own.add(mac)
    # No SSO headers = direct socket access (root/caddy group only): local admin.
    local = not user and not groups
    return {
        "user": user or None,
        "groups": sorted(set(groups)),
        "admin": local or "admins" in groups,
        "auth": "local" if local else "sso",
        "clientIp": ip,
        "ownMacs": sorted(own),
    }


def authorized(me, mac):
    return me["admin"] or mac in me["ownMacs"]


# -------------------------------------------------------------------- state

def build_rows(records, me):
    leases = active_leases()
    neigh = read_neigh()
    ip_by_mac = {mac: lease["ip"] for mac, lease in leases.items()}
    for ip, mac in neigh.items():
        ip_by_mac.setdefault(mac, ip)
    macs = set(records) | set(leases) | set(me["ownMacs"])
    rows = []
    for mac in macs:
        rec = records.get(mac)
        lease = leases.get(mac)
        ip = ip_by_mac.get(mac)
        name = (lease and lease["name"]) or (rec and rec["label"]) or None
        rows.append({
            "mac": mac,
            "label": (rec or {}).get("label", ""),
            "name": name,
            "ip": ip,
            "hasLease": lease is not None,
            "leaseExpires": lease["expires"] if lease else None,
            "inNeigh": mac in neigh.values(),
            "vendor": vendor_for(mac),
            "vpn": bool(rec and rec["enabled"]),
            "configured": rec is not None,
            "exit": (rec or {}).get("exit", DEFAULT_EXIT),
            "blocker": (rec or {}).get("blocker", DEFAULT_BLOCKER),
            "own": mac in me["ownMacs"],
        })
    rows.sort(key=lambda r: ((r["name"] or r["ip"] or r["mac"]).lower(), r["mac"]))
    if not me["admin"]:
        rows = [r for r in rows if r["own"]]
    return rows


def build_state(me):
    with locked():
        records = selected()
    rows = build_rows(records, me)
    in_use = {}
    for r in records.values():
        if r["enabled"]:
            in_use[r["exit"]] = in_use.get(r["exit"], 0) + 1
    tunnels = []
    for e in EXITS:
        used_by = in_use.get(e["id"], 0)
        # Only query wg for tunnels that should exist; the other ~90
        # catalog countries are just available-on-demand entries.
        if e.get("static") or used_by or e["id"] in ENSURED_DYNAMIC:
            t = tunnel_status(e["iface"])
        else:
            t = {"iface": e["iface"], "up": False, "state": "available",
                 "endpoint": None, "listenPort": None, "latestHandshake": None,
                 "handshakeAgeSec": None, "rxBytes": 0, "txBytes": 0}
        tunnels.append({**t, "id": e["id"], "label": e.get("label", e["id"]),
                        "city": e.get("city", ""), "flag": e.get("flag", ""),
                        "default": bool(e.get("default")),
                        "static": bool(e.get("static")), "inUse": used_by})
    return {
        "generatedAt": int(time.time()),
        "me": me,
        "exits": [{k: e.get(k) for k in ("id", "label", "city", "flag", "iface", "default")}
                  for e in EXITS],
        "blockers": [{k: b.get(k) for k in ("id", "label", "desc", "port")}
                     for b in BLOCKERS],
        "tunnels": tunnels,
        "devices": rows,
        "summary": {
            "devices": len(rows),
            "vpnOn": sum(1 for r in rows if r["vpn"]),
            "direct": sum(1 for r in rows if not r["vpn"]),
            "leases": sum(1 for r in rows if r["hasLease"]),
            "tunnelsUp": sum(1 for t in tunnels if t["up"]),
            "tunnelsTotal": len(tunnels),
            "exitsTotal": len(EXITS),
        },
    }


# ---------------------------------------------------------------------- UI

def _noscript_rows(state):
    rows = []
    for d in state["devices"]:
        exit_label = next((e["label"] for e in state["exits"] if e["id"] == d["exit"]), d["exit"])
        blocker_label = next((b["label"] for b in state["blockers"] if b["id"] == d["blocker"]), d["blocker"])
        name = escape(d["name"] or d["ip"] or "–")
        status = "Mullvad" if d["vpn"] else "Direkt"
        toggle = "off" if d["vpn"] else "on"
        btn = "Direkt nutzen" if d["vpn"] else "VPN nutzen"
        own = " · dein Gerät" if d["own"] else ""
        rows.append(
            f"<tr><td>{name}</td><td>{escape(d['ip'] or '–')}</td><td><code>{escape(d['mac'])}</code></td>"
            f"<td>{status} · {escape(exit_label)} · {escape(blocker_label)}{escape(own)}</td>"
            f"<td><form method=\"post\" action=\"/\"><input type=\"hidden\" name=\"mac\" value=\"{escape(d['mac'])}\">"
            f"<button name=\"mode\" value=\"{toggle}\">{btn}</button></form></td></tr>"
        )
    return "".join(rows) or "<tr><td colspan=\"5\">Keine Geräte sichtbar.</td></tr>"


INDEX_HTML = """<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>LAN-VPN · mireo</title>
<style>
  :root {
    color-scheme: dark light;
    --bg: #171321; --bg2: #221a33; --card: #251e38; --card2: #2c2444;
    --text: #f3eefc; --muted: #a79fc0; --border: #ffffff14;
    --pink: #ff8fab; --mint: #7ee2a0; --lav: #b39dff; --peach: #ffb38a; --sky: #8fd0ff;
    --shadow: 0 12px 32px #00000055; --radius: 22px;
  }
  @media (prefers-color-scheme: light) {
    :root {
      --bg: #f6f0fa; --bg2: #fff5f8; --card: #ffffff; --card2: #f3ecfc;
      --text: #3d3358; --muted: #8b81a8; --border: #3d33581f; --shadow: 0 12px 32px #b39dff33;
    }
  }
  * { box-sizing: border-box; }
  body { margin: 0; color: var(--text); font-family: ui-rounded, "SF Pro Rounded", Nunito, "Segoe UI", system-ui, sans-serif;
         background: linear-gradient(145deg, var(--bg), var(--bg2)); min-height: 100vh; }
  .wrap { max-width: 1120px; margin: 0 auto; padding: 20px 18px 40px; }
  header.top { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
  .hello h1 { margin: 0; font-size: 1.55rem; letter-spacing: .01em; }
  .hello p { margin: .15rem 0 0; color: var(--muted); font-size: .92rem; }
  .clock { text-align: right; color: var(--muted); font-size: .9rem; }
  .clock b { display: block; font-size: 1.3rem; color: var(--text); font-variant-numeric: tabular-nums; }
  .pill { display: inline-flex; align-items: center; gap: .45rem; background: var(--card); border: 1px solid var(--border);
          border-radius: 999px; padding: .35rem .85rem; font-size: .85rem; box-shadow: var(--shadow); }
  .pill .dot { width: .6rem; height: .6rem; border-radius: 50%; background: var(--mint); box-shadow: 0 0 10px var(--mint); animation: pulse 2.2s infinite; }
  .pill.warn .dot { background: var(--peach); box-shadow: 0 0 10px var(--peach); }
  @keyframes pulse { 0%,100% { opacity: 1; } 50% { opacity: .35; } }
  .hero-stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: 14px; margin-top: 18px; }
  .stat { background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 12px 16px; box-shadow: var(--shadow); }
  .stat .label { color: var(--muted); font-size: .8rem; }
  .stat .value { font-size: 1.5rem; font-weight: 800; margin-top: .15rem; font-variant-numeric: tabular-nums; }
  .stat .sub { color: var(--muted); font-size: .82rem; margin-top: .1rem; }
  .tunnels { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 14px; margin-top: 14px; }
  .tunnel { background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 12px 16px; box-shadow: var(--shadow); }
  .tunnel .row1 { display: flex; align-items: center; gap: .5rem; font-weight: 700; }
  .tunnel .dot { width: .6rem; height: .6rem; border-radius: 50%; background: #888; }
  .tunnel.up .dot { background: var(--mint); box-shadow: 0 0 8px var(--mint); }
  .tunnel.stale .dot { background: var(--peach); box-shadow: 0 0 8px var(--peach); }
  .tunnel .meta { color: var(--muted); font-size: .8rem; margin-top: .3rem; font-variant-numeric: tabular-nums; }
  .toolbar { display: flex; flex-wrap: wrap; gap: .7rem; align-items: center; margin-top: 22px; }
  .toolbar h2 { margin: 0; font-size: 1.2rem; }
  input[type=search], input[type=text], select {
    background: var(--card); color: var(--text); border: 1px solid var(--border);
    border-radius: 999px; padding: .5rem .9rem; font: inherit; outline: none; box-shadow: var(--shadow);
  }
  input[type=search] { flex: 1 1 200px; }
  input:focus, select:focus { border-color: var(--pink); }
  .chip { background: var(--card); color: var(--muted); border: 1px solid var(--border); border-radius: 999px;
          padding: .45rem 1rem; font: inherit; cursor: pointer; box-shadow: var(--shadow); }
  .chip.active { color: #231631; font-weight: 700; background: linear-gradient(90deg, var(--pink), var(--lav)); border: none; }
  .switch { display: inline-flex; align-items: center; gap: .5rem; font-size: .9rem; cursor: pointer; }
  .switch input { appearance: none; width: 46px; height: 26px; border-radius: 999px; background: #88888855; position: relative; cursor: pointer; transition: background .2s; margin: 0; }
  .switch input::after { content: ""; position: absolute; top: 3px; left: 3px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .2s; }
  .switch input:checked { background: var(--mint); }
  .switch input:checked::after { left: 23px; }
  button.action { background: linear-gradient(90deg, var(--pink), var(--lav)); color: #231631; border: none; font: inherit;
                  font-weight: 700; border-radius: 999px; padding: .55rem 1.15rem; cursor: pointer; box-shadow: var(--shadow); }
  button.ghost { background: var(--card2); color: var(--muted); border: 1px solid var(--border); font: inherit;
                 border-radius: 999px; padding: .4rem .9rem; cursor: pointer; }
  button:disabled { opacity: .5; cursor: wait; }
  .tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(270px, 1fr)); gap: 14px; margin-top: 16px; }
  .tile { background: var(--card); border: 1px solid var(--border); border-radius: 20px; box-shadow: var(--shadow);
          padding: 14px 16px; display: flex; flex-direction: column; gap: .45rem; }
  .tile.mine { outline: 2px solid var(--pink); }
  .tile.offline { opacity: .6; filter: saturate(.5); }
  .tile .row1 { display: flex; align-items: center; gap: .7rem; }
  .avatar { width: 44px; height: 44px; border-radius: 50%; flex: none; display: grid; place-items: center;
            font-weight: 800; font-size: 1.05rem; color: #2b2135; }
  .tile .name { font-weight: 700; overflow-wrap: anywhere; }
  .tile .status { margin-left: auto; font-size: .78rem; color: var(--muted); display: inline-flex; align-items: center; gap: .35rem; white-space: nowrap; }
  .tile .status .dot { width: .55rem; height: .55rem; border-radius: 50%; background: #888; }
  .tile.vpn .status .dot { background: var(--mint); box-shadow: 0 0 8px var(--mint); }
  .tile.direct .status .dot { background: var(--sky); box-shadow: 0 0 8px var(--sky); }
  .tile .meta { color: var(--muted); font-size: .8rem; }
  .mono { font-family: ui-monospace, "JetBrains Mono", monospace; font-size: .84rem; }
  .badge { display: inline-block; background: var(--card2); border: 1px solid var(--border); color: var(--sky);
           border-radius: 999px; padding: .05rem .55rem; margin: .15rem .2rem 0 0; font-size: .75rem; }
  .badge.mine { color: var(--pink); }
  .badge.vpn { color: var(--mint); }
  .tile .controls { display: flex; flex-wrap: wrap; gap: .5rem; align-items: center; margin-top: auto; padding-top: .4rem; }
  .tile .controls select { max-width: 100%; font-size: .85rem; padding: .35rem .7rem; }
  .tile .label-row { display: flex; gap: .4rem; }
  .tile .label-row input { flex: 1; min-width: 0; font-size: .85rem; padding: .35rem .7rem; }
  .card { background: var(--card); border: 1px solid var(--border); border-radius: var(--radius); box-shadow: var(--shadow);
          padding: 18px 20px; margin-top: 18px; }
  .card h2 { margin: 0 0 4px; font-size: 1.08rem; }
  .card .hint { color: var(--muted); font-size: .85rem; margin: 0 0 12px; }
  .card form.add { display: flex; flex-wrap: wrap; gap: .6rem; align-items: center; }
  #toast { position: fixed; left: 50%; transform: translateX(-50%); bottom: 22px; background: var(--card2); color: var(--text);
           border: 1px solid var(--border); border-radius: 999px; padding: .6rem 1.2rem; box-shadow: var(--shadow);
           opacity: 0; pointer-events: none; transition: opacity .3s; z-index: 10; max-width: 90vw; }
  #toast.show { opacity: 1; }
  #err { color: var(--pink); min-height: 1.2em; margin: .4rem 0 0; }
  table { border-collapse: collapse; width: 100%; } td, th { padding: .4rem; text-align: left; }
  footer { color: var(--muted); font-size: .85rem; margin-top: 20px; text-align: center; }
  @media (prefers-reduced-motion: reduce) { * { animation: none !important; transition: none !important; } }
</style>
</head>
<body>
<div class="wrap">
  <header class="top">
    <div class="hello">
      <h1>🔐 LAN-VPN · mireo</h1>
      <p>Mullvad pro Gerät: Exit-Land und Blocker-Profile — nur dein eigenes Gerät, Admins sehen alles.</p>
    </div>
    <div>
      <span class="pill" id="state-pill"><span class="dot"></span><span id="tunnel-state">Tunnel …</span></span>
      <div class="clock"><b id="clock">--:--:--</b><span id="me-line">…</span></div>
    </div>
  </header>

  <p id="own-hint" hidden></p>
  <div class="hero-stats">
    <div class="stat"><div class="label">🛡️ Geräte über VPN</div><div class="value" id="stat-vpn">–</div><div class="sub" id="stat-direct">direkt: –</div></div>
    <div class="stat"><div class="label">📡 DHCP-Leases aktiv</div><div class="value" id="stat-leases">–</div><div class="sub" id="stat-devices">Geräte gesamt: –</div></div>
    <div class="stat"><div class="label">🚫 Blocker-Verteilung</div><div class="value" id="stat-blockers" style="font-size:1.1rem">–</div><div class="sub">nur VPN-Geräte</div></div>
    <div class="stat"><div class="label">🔄 Zuletzt aktualisiert</div><div class="value" id="stat-updated" style="font-size:1.1rem">–</div><div class="sub">Auto-Refresh 10 s</div></div>
  </div>

  <div class="tunnels" id="tunnels"></div>
  <p id="err"></p>

  <div class="toolbar">
    <h2>🏠 Geräte</h2>
    <input type="search" id="q" placeholder="Gerät, IP, MAC oder Land suchen …" autocomplete="off">
    <button class="chip active" data-filter="all" type="button">Alle</button>
    <button class="chip" data-filter="vpn" type="button">VPN</button>
    <button class="chip" data-filter="direct" type="button">Direkt</button>
    <button class="chip" data-filter="nolease" type="button">Ohne Lease</button>
    <select id="sort" aria-label="Sortierung">
      <option value="name">Name</option>
      <option value="ip">IP</option>
      <option value="lease">Lease-Ablauf</option>
      <option value="mac">MAC</option>
    </select>
    <button class="action" id="refresh" type="button">↻ Aktualisieren</button>
  </div>
  <div class="tiles" id="tiles"></div>

  <section class="card">
    <h2>➕ Gerät von Hand eintragen</h2>
    <p class="hint" id="add-hint">Für Geräte ohne DHCP-Lease (feste IP): MAC-Adresse des Geräts — am besten die feste MAC im WLAN des Geräts.</p>
    <form class="add" id="add-form">
      <input type="text" name="mac" placeholder="00:11:22:33:44:55" required maxlength="17" autocomplete="off" aria-label="MAC-Adresse">
      <input type="text" name="label" placeholder="Name (optional)" maxlength="40" autocomplete="off" aria-label="Name">
      <select name="exit" aria-label="Exit-Land"></select>
      <select name="blocker" aria-label="Blocker-Profil"></select>
      <button class="action" type="submit">VPN nutzen</button>
    </form>
  </section>

  <section class="card">
    <h2>ℹ️ So funktioniert es</h2>
    <p class="hint" id="how-blockers"></p>
    <p class="hint">VPN-Geräte: IPv4 + DNS über Mullvad (fail-closed — fällt der Tunnel aus, bleibt Internet gesperrt, lokale Dienste bleiben erreichbar), IPv6 ins Internet gesperrt. „Keine Blocker“ = Mullvad-DNS direkt im Tunnel; „Standard“/„Strikt“ = AdGuard Home davor (dessen Upstream geht verschlüsselt direkt raus, nicht über den Exit-Tunnel). Nach dem Umschalten ggf. Verbindungen neu öffnen. Ausgang prüfen: <a href="https://mullvad.net/check" target="_blank" rel="noopener">Mullvad Check</a>.</p>
  </section>

  <noscript>
    <div class="card"><h2>🔐 LAN-VPN (ohne JavaScript)</h2>
    <div style="overflow-x:auto"><table><thead><tr><th>Gerät</th><th>IPv4</th><th>MAC</th><th>Status</th><th>Umschalten</th></tr></thead>
    <tbody>__NOSCRIPT_ROWS__</tbody></table></div></div>
  </noscript>

  <footer>lan-vpn · mireo · ein Tunnel pro Exit-Land, ein DNS-Pfad pro Blocker-Profil</footer>
</div>
<div id="toast" role="status" aria-live="polite"></div>
<script type="application/json" id="state-data">__STATE_JSON__</script>
<script>
"use strict";
const $ = id => document.getElementById(id);
const fmtInt = n => Math.round(n || 0).toLocaleString("de-DE");
function fmtBytes(n) {
  if (n == null) return "–";
  const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0; n = +n;
  while (n >= 1000 && i < u.length - 1) { n /= 1000; i++; }
  return n.toLocaleString("de-DE", {maximumFractionDigits: i ? 1 : 0}) + " " + u[i];
}
const fmtRate = n => n == null ? "–" : fmtBytes(n) + "/s";
function relTime(ts) {
  if (ts == null) return "nie";
  const s = Math.max(0, Math.floor(Date.now() / 1000) - ts);
  if (s < 60) return "vor " + s + " s";
  if (s < 3600) return "vor " + Math.floor(s / 60) + " Min";
  if (s < 86400) return "vor " + Math.floor(s / 3600) + " Std";
  return "vor " + Math.floor(s / 86400) + " Tagen";
}
const fmtClock = ts => ts == null ? "–" : new Date(ts * 1000).toLocaleTimeString("de-DE", {hour: "2-digit", minute: "2-digit"});
function el(tag, cls, text) { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; }
function hueFor(key) { let h = 0; for (const c of String(key)) h = (h * 31 + c.charCodeAt(0)) % 360; return h; }
function toast(msg) { const t = $("toast"); t.textContent = msg; t.classList.add("show"); setTimeout(() => t.classList.remove("show"), 3200); }

let lastData = null;
const prevTunnel = new Map();
const ui = {filter: "all"};

function exitLabel(d, id) { const e = (d.exits || []).find(x => x.id === id); return e ? (e.flag + " " + e.label + " · " + e.city) : id; }
function blockerLabel(d, id) { const b = (d.blockers || []).find(x => x.id === id); return b ? b.label : id; }

function renderTunnels(d) {
  const box = $("tunnels"); box.replaceChildren();
  const now = Date.now() / 1000;
  // Only tunnels that should exist get a card; the other catalog
  // countries are on-demand entries in the device selects.
  const shown = (d.tunnels || []).filter(t => t.static || t.inUse > 0 || t.up || t.state === "stale");
  for (const t of shown) {
    const card = el("div", "tunnel " + t.state);
    const row = el("div", "row1");
    row.appendChild(el("span", "dot"));
    row.appendChild(el("span", null, t.flag + " " + t.label + " · " + t.city));
    row.appendChild(el("span", "badge mono", t.iface));
    if (t.default) row.appendChild(el("span", "badge", "Standard"));
    card.appendChild(row);
    const prev = prevTunnel.get(t.iface);
    let rate = "";
    if (prev && now > prev.ts) {
      const dt = now - prev.ts;
      rate = " · ↓ " + fmtRate(Math.max(0, t.rxBytes - prev.rx) / dt) + " ↑ " + fmtRate(Math.max(0, t.txBytes - prev.tx) / dt);
    }
    prevTunnel.set(t.iface, {ts: now, rx: t.rxBytes, tx: t.txBytes});
    const meta = [t.state === "up" ? "Handshake " + relTime(t.latestHandshake)
      : t.state === "stale" ? "Handshake alt (" + relTime(t.latestHandshake) + ")"
      : "kein Handshake",
      "Endpoint " + (t.endpoint || "–"),
      "↓ " + fmtBytes(t.rxBytes) + " · ↑ " + fmtBytes(t.txBytes) + rate].join(" · ");
    card.appendChild(el("div", "meta", meta));
    box.appendChild(card);
  }
  const up = shown.filter(t => t.up).length;
  const down = shown.some(t => t.state === "down");
  $("tunnel-state").textContent = up + " Tunnel aktiv · " + ((d.summary || {}).exitsTotal || (d.tunnels || []).length) + " Länder verfügbar";
  $("state-pill").classList.toggle("warn", down);
}

function fillSelect(sel, items, value, fmt) {
  sel.replaceChildren();
  for (const it of items) {
    const o = el("option", null, fmt(it));
    o.value = it.id; if (it.id === value) o.selected = true;
    sel.appendChild(o);
  }
}

function filteredDevices(d) {
  const q = $("q").value.trim().toLowerCase();
  const sort = $("sort").value;
  let list = [...(d.devices || [])];
  if (ui.filter === "vpn") list = list.filter(x => x.vpn);
  if (ui.filter === "direct") list = list.filter(x => !x.vpn);
  if (ui.filter === "nolease") list = list.filter(x => !x.hasLease);
  if (q) list = list.filter(x => [x.name || "", x.label || "", x.mac || "", x.ip || "",
      exitLabel(d, x.exit), blockerLabel(d, x.blocker), x.vendor || ""].join(" ").toLowerCase().includes(q));
  const by = {
    name: (a, b) => (a.name || a.ip || a.mac).localeCompare(b.name || b.ip || b.mac, "de"),
    ip: (a, b) => (a.ip || "999").localeCompare(b.ip || "999", "de", {numeric: true}),
    lease: (a, b) => (a.leaseExpires || Infinity) - (b.leaseExpires || Infinity),
    mac: (a, b) => a.mac.localeCompare(b.mac),
  };
  return list.sort(by[sort] || by.name);
}

function renderDevices(d) {
  const box = $("tiles"); box.replaceChildren();
  for (const dev of filteredDevices(d)) {
    const name = dev.name || dev.label || dev.ip || "Unbekannt";
    const tile = el("div", "tile" + (dev.vpn ? " vpn" : " direct") + (dev.hasLease || dev.inNeigh ? "" : " offline") + (dev.own ? " mine" : ""));
    const row = el("div", "row1");
    const av = el("div", "avatar", name.trim().charAt(0).toUpperCase() || "?");
    av.style.background = "hsl(" + hueFor(dev.mac || name) + " 75% 72%)";
    row.appendChild(av);
    row.appendChild(el("div", "name", name));
    const st = el("span", "status");
    st.appendChild(el("span", "dot"));
    st.appendChild(el("span", null, dev.vpn ? "Mullvad" : "Direkt"));
    row.appendChild(st);
    tile.appendChild(row);
    tile.appendChild(el("div", "mono", dev.ip ? dev.ip + " · " + dev.mac : dev.mac));
    tile.appendChild(el("div", "meta", dev.vendor + (dev.hasLease
      ? (dev.leaseExpires === 0 ? " · Lease unbefristet" : " · Lease bis " + fmtClock(dev.leaseExpires))
      : " · kein aktiver DHCP-Lease")));
    const badges = el("div");
    if (dev.own) badges.appendChild(el("span", "badge mine", "⭐ Dein Gerät"));
    badges.appendChild(el("span", "badge" + (dev.vpn ? " vpn" : ""), dev.vpn ? exitLabel(d, dev.exit) : "ohne VPN"));
    badges.appendChild(el("span", "badge", "🚫 " + blockerLabel(d, dev.blocker)));
    tile.appendChild(badges);

    const form = el("form"); form.method = "post"; form.action = "/"; form.dataset.mac = dev.mac;
    const ctrl = el("div", "controls");
    const sw = el("label", "switch");
    const cb = el("input"); cb.type = "checkbox"; cb.checked = !!dev.vpn; cb.dataset.role = "enabled";
    cb.setAttribute("aria-label", "VPN für " + name + " umschalten");
    sw.appendChild(cb); sw.appendChild(el("span", null, "VPN"));
    ctrl.appendChild(sw);
    const exitSel = el("select"); exitSel.name = "exit"; exitSel.dataset.role = "exit";
    exitSel.setAttribute("aria-label", "Exit-Land");
    fillSelect(exitSel, d.exits || [], dev.exit, e => e.flag + " " + e.label + " · " + e.city);
    ctrl.appendChild(exitSel);
    const blockerSel = el("select"); blockerSel.name = "blocker"; blockerSel.dataset.role = "blocker";
    blockerSel.setAttribute("aria-label", "Blocker-Profil");
    fillSelect(blockerSel, d.blockers || [], dev.blocker, b => "🚫 " + b.label);
    blockerSel.title = (d.blockers || []).map(b => b.label + ": " + (b.desc || "")).join("\\n");
    ctrl.appendChild(blockerSel);
    form.appendChild(ctrl);
    const lrow = el("div", "label-row");
    const lab = el("input"); lab.type = "text"; lab.name = "label"; lab.value = dev.label || "";
    lab.placeholder = "Eigener Name …"; lab.maxLength = 40; lab.dataset.role = "label";
    lab.setAttribute("aria-label", "Gerätename");
    lrow.appendChild(lab);
    const save = el("button", "ghost", "💾"); save.type = "submit"; save.title = "Name speichern";
    lrow.appendChild(save);
    form.appendChild(lrow);
    if (d.me.admin && dev.configured && !dev.hasLease) {
      const rm = el("button", "ghost", "🗑 Eintrag löschen"); rm.type = "button"; rm.dataset.action = "remove";
      form.appendChild(rm);
    }
    tile.appendChild(form);
    box.appendChild(tile);
  }
  if (!box.children.length) box.appendChild(el("p", null, "Keine Geräte passen zur Auswahl. 🔍"));
}

function render(d) {
  lastData = d;
  const s = d.summary || {};
  $("stat-vpn").textContent = s.vpnOn ?? "–";
  $("stat-direct").textContent = "direkt: " + (s.direct ?? "–");
  $("stat-leases").textContent = s.leases ?? "–";
  $("stat-devices").textContent = "Geräte gesamt: " + (s.devices ?? "–");
  $("stat-updated").textContent = fmtClock(d.generatedAt);
  const counts = {};
  for (const x of d.devices || []) if (x.vpn) counts[x.blocker] = (counts[x.blocker] || 0) + 1;
  $("stat-blockers").textContent = Object.entries(counts).map(([k, v]) => blockerLabel(d, k) + " " + v).join(" · ") || "–";
  const me = d.me || {};
  $("me-line").textContent = me.user ? me.user + (me.admin ? " · Admin" : " · nur eigenes Gerät") : (me.auth === "local" ? "lokal (Admin)" : "nicht angemeldet");
  const hint = $("own-hint");
  if (!me.admin && !(me.ownMacs || []).length) {
    hint.hidden = false;
    hint.textContent = "⚠️ Dein Gerät konnte nicht erkannt werden (kein DHCP-Lease / keine Nachbartabelle für " + (me.clientIp || "deine IP") + "). Bitte ein Admin einmalig helfen oder dem Gerät eine DHCP-Adresse geben.";
  } else if (!me.admin) {
    hint.hidden = false;
    hint.textContent = "⭐ Du steuerst nur dein eigenes Gerät (" + (me.ownMacs || []).join(", ") + ").";
  } else hint.hidden = true;
  const addHint = $("add-hint");
  if (!me.admin && (me.ownMacs || []).length)
    addHint.textContent = "Eigenes Gerät eintragen: " + me.ownMacs.join(", ");
  $("how-blockers").textContent = "Blocker-Profile: " + (d.blockers || []).map(b => b.label + " = " + (b.desc || "")).join(" · ") + ".";
  const addForm = $("add-form");
  const defExit = (d.exits || []).find(e => e.default) || (d.exits || [])[0];
  fillSelect(addForm.exit, d.exits || [], defExit && defExit.id, e => e.flag + " " + e.label + " · " + e.city);
  fillSelect(addForm.blocker, d.blockers || [], "adguard", b => "🚫 " + b.label);
  renderTunnels(d);
  renderDevices(d);
  $("err").textContent = "";
}

async function postDevice(params) {
  const body = new URLSearchParams(params);
  const r = await fetch("/", {method: "POST", headers: {"Accept": "application/json",
      "Content-Type": "application/x-www-form-urlencoded"}, body});
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.error || ("HTTP " + r.status));
  return data;
}

async function refresh() {
  try {
    const r = await fetch("/api/state", {cache: "no-store"});
    if (!r.ok) throw new Error("HTTP " + r.status);
    const data = await r.json();
    // Don't clobber an in-progress edit on a tile while polling.
    const ae = document.activeElement;
    const editing = ae && ae.closest && ae.closest("#tiles");
    if (editing) { lastData = data; return; }
    render(data);
  } catch (e) { $("err").textContent = "API nicht erreichbar: " + e; }
}

$("tiles").addEventListener("change", async ev => {
  const role = ev.target.dataset && ev.target.dataset.role;
  if (!["enabled", "exit", "blocker", "label"].includes(role)) return;
  const form = ev.target.closest("form"); if (!form) return;
  const q = s => form.querySelector("[data-role=" + s + "]");
  try {
    const data = await postDevice({mac: form.dataset.mac, mode: q("enabled").checked ? "on" : "off",
      exit: q("exit").value, blocker: q("blocker").value, label: q("label").value});
    toast("✓ Gespeichert");
    if (data.state) render(data.state);
  } catch (e) { toast("⚠️ " + e.message); refresh(); }
});
$("tiles").addEventListener("submit", async ev => {
  ev.preventDefault();
  const form = ev.target;
  if (ev.target.dataset && ev.target.dataset.mac) {
    const q = s => form.querySelector("[data-role=" + s + "]");
    try {
      const data = await postDevice({mac: form.dataset.mac, mode: q("enabled").checked ? "on" : "off",
        exit: q("exit").value, blocker: q("blocker").value, label: q("label").value});
      toast("✓ Name gespeichert");
      if (data.state) render(data.state);
    } catch (e) { toast("⚠️ " + e.message); }
  }
});
$("tiles").addEventListener("click", async ev => {
  if (!ev.target.dataset || ev.target.dataset.action !== "remove") return;
  const form = ev.target.closest("form"); if (!form) return;
  if (!confirm("Geräte-Eintrag wirklich löschen?")) return;
  try {
    const data = await postDevice({mac: form.dataset.mac, action: "remove", mode: "keep"});
    toast("🗑 Eintrag gelöscht");
    if (data.state) render(data.state);
  } catch (e) { toast("⚠️ " + e.message); }
});
$("add-form").addEventListener("submit", async ev => {
  ev.preventDefault();
  const f = ev.target;
  try {
    const data = await postDevice({mac: f.mac.value, mode: "on", label: f.label.value,
      exit: f.exit.value, blocker: f.blocker.value});
    toast("✓ Gerät eingetragen");
    f.reset();
    if (data.state) render(data.state);
  } catch (e) { toast("⚠️ " + e.message); }
});
$("refresh").addEventListener("click", refresh);
for (const id of ["q", "sort"]) $(id).addEventListener("input", () => { if (lastData) renderDevices(lastData); });
document.querySelectorAll("[data-filter]").forEach(btn => btn.addEventListener("click", () => {
  document.querySelectorAll("[data-filter]").forEach(b => b.classList.toggle("active", b === btn));
  ui.filter = btn.dataset.filter;
  if (lastData) renderDevices(lastData);
}));
function tickClock() { $("clock").textContent = new Date().toLocaleTimeString("de-DE"); }
tickClock(); setInterval(tickClock, 1000);
const initial = document.getElementById("state-data");
if (initial) { try { render(JSON.parse(initial.textContent)); } catch (e) { /* refresh below */ } }
refresh();
setInterval(() => { if (!document.hidden) refresh(); }, 10000);
</script>
</body>
</html>
"""


def render_page(me):
    state = build_state(me)
    raw = json.dumps(state, ensure_ascii=False)
    raw = raw.replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")
    return INDEX_HTML.replace("__STATE_JSON__", raw).replace(
        "__NOSCRIPT_ROWS__", _noscript_rows(state)).encode()


# ------------------------------------------------------------------ handler

class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        # Unix sockets do not supply a peer IP address.
        print(fmt % args, file=sys.stderr)

    def _send(self, code, body, ctype, extra=None):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        if extra:
            for k, v in extra.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def _send_json(self, code, obj):
        self._send(code, json.dumps(obj, ensure_ascii=False), "application/json")

    def _wants_json(self):
        return "application/json" in self.headers.get("Accept", "")

    def _fail(self, code, message):
        if self._wants_json():
            self._send_json(code, {"error": message})
        else:
            self.send_error(code, message)

    def do_GET(self):
        path = urlsplit(self.path).path
        if path not in ("/", "/api/state", "/healthz"):
            self.send_error(404)
            return
        if path == "/healthz":
            self._send_json(200, {"ok": True})
            return
        me = identity(self.headers)
        try:
            if path == "/api/state":
                self._send_json(200, build_state(me))
                return
            page = render_page(me)
        except (OSError, ValueError) as error:
            print(error, file=sys.stderr)
            self._fail(503, "Could not read VPN selection")
            return
        self._send(200, page, "text/html; charset=utf-8", {
            "Content-Security-Policy": (
                "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                "connect-src 'self'; form-action 'self'; frame-ancestors 'none'"
            ),
        })

    def do_POST(self):
        if urlsplit(self.path).path != "/":
            self.send_error(404)
            return
        if self.headers.get("Origin") != ORIGIN:
            self._fail(403, "Bad origin")
            return
        me = identity(self.headers)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 2048:
                raise ValueError()
            fields = parse_qs(self.rfile.read(length).decode(), max_num_fields=8)
            mac = normalize_mac(fields["mac"][0])
            mode = fields.get("mode", ["keep"])[0]
            action = fields.get("action", ["set"])[0]
            exit_id = fields.get("exit", [None])[0]
            blocker = fields.get("blocker", [None])[0]
            label = sanitize_label(fields.get("label", [""])[0])
            if not mac or mode not in ("on", "off", "keep") or action not in ("set", "remove"):
                raise ValueError()
            if exit_id is not None and exit_id not in EXIT_IDS:
                raise ValueError()
            if blocker is not None and blocker not in BLOCKER_IDS:
                raise ValueError()
        except (KeyError, ValueError, UnicodeDecodeError):
            self._fail(400, "Invalid device or mode")
            return
        if not authorized(me, mac):
            self._fail(403, "Nur dein eigenes Gerät darfst du steuern")
            return
        try:
            with locked():
                records = selected()
                old = {m: dict(r) for m, r in records.items()}
                if action == "remove":
                    if not me["admin"]:
                        raise PermissionError()
                    records.pop(mac, None)
                else:
                    rec = records.get(mac) or {
                        "mac": mac, "label": "", "exit": DEFAULT_EXIT,
                        "blocker": DEFAULT_BLOCKER, "enabled": False,
                    }
                    if mode != "keep":
                        rec["enabled"] = mode == "on"
                    if exit_id is not None:
                        rec["exit"] = exit_id
                    if blocker is not None:
                        rec["blocker"] = blocker
                    if "label" in fields:
                        rec["label"] = label
                    records[mac] = rec
                # Dynamic countries: routing infra + tunnel up BEFORE
                # persisting, so a device never lands on an exit whose
                # mark rule does not exist yet (that would leak direct).
                # Probe first: an external rules reload may have dropped
                # dynamic sets this process still believes exist.
                probe_sets()
                reconcile_tunnels(records)
                if records != old:
                    persist(records)
                    try:
                        nft("".join(set_commands(records)))
                    except (OSError, subprocess.CalledProcessError):
                        persist(old)
                        try:
                            nft("".join(set_commands(old)))
                        except Exception:
                            pass
                        raise
                    gone = ({r["exit"] for r in old.values() if r["enabled"]}
                            - {r["exit"] for r in records.values() if r["enabled"]}
                            - STATIC_IDS)
                    for exit_id in sorted(gone):
                        teardown_tunnel(exit_id)
        except PermissionError:
            self._fail(403, "Nur Admins dürfen Einträge löschen")
            return
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(error, file=sys.stderr)
            self._fail(503, "Could not change VPN selection")
            return
        if self._wants_json():
            self._send_json(200, {"ok": True, "state": build_state(me)})
            return
        self.send_response(303)
        self.send_header("Location", "/")
        self.end_headers()

    def setup(self):
        self.request.settimeout(10)
        super().setup()


# ----------------------------------------------------------------- selftest

def selftest():
    # Catalog-independent: pin the ids the fixtures below rely on.
    global EXIT_IDS, BLOCKER_IDS, EXITS, BLOCKERS, STATIC_IDS
    EXITS = [{"id": i, "iface": f"wg-lan-{i}", "static": i == "nl",
              "dir": "/var/lib/mullvad-lan-x", "table": 820,
              "mark": "0x02000000"} for i in ("nl", "de", "se")]
    STATIC_IDS = {"nl"}
    BLOCKERS = [{"id": b, "port": p} for b, p in (("none", 5354), ("adguard", 5355), ("strict", 5356))]
    EXIT_IDS = [e["id"] for e in EXITS]
    BLOCKER_IDS = [b["id"] for b in BLOCKERS]
    # MAC normalization / validation
    assert normalize_mac("AA-BB-CC-DD-EE-FF") == "aa:bb:cc:dd:ee:ff"
    assert normalize_mac("aabb.ccdd.eeff") == "aa:bb:cc:dd:ee:ff"
    assert normalize_mac("AABBCCDDEEFF") == "aa:bb:cc:dd:ee:ff"
    assert normalize_mac("aa:bb:cc:dd:ee:ff") == "aa:bb:cc:dd:ee:ff"
    assert normalize_mac("01:00:5e:00:00:01") is None  # multicast
    assert normalize_mac("garbage") is None
    assert normalize_mac("") is None

    # Legacy + JSON state parsing / migration
    legacy = parse_records("02:00:00:00:00:02\n")
    assert legacy["02:00:00:00:00:02"]["enabled"] is True
    assert legacy["02:00:00:00:00:02"]["exit"] == DEFAULT_EXIT
    mixed = parse_records(
        '02:00:00:00:00:02\n'
        '{"mac": "AA:BB:CC:DD:EE:FF", "label": "Phone", "exit": "de", '
        '"blocker": "strict", "enabled": false}\n')
    assert mixed["aa:bb:cc:dd:ee:ff"]["exit"] == "de"
    assert mixed["aa:bb:cc:dd:ee:ff"]["enabled"] is False
    assert mixed["aa:bb:cc:dd:ee:ff"]["label"] == "Phone"
    roundtrip = parse_records(serialize_records(mixed))
    assert roundtrip == mixed
    # Unknown exit/blocker in state falls back instead of crashing boot.
    weird = parse_records('{"mac": "aa:bb:cc:dd:ee:ff", "exit": "xx", "blocker": "yy"}\n')
    assert weird["aa:bb:cc:dd:ee:ff"]["exit"] == DEFAULT_EXIT

    # nft set commands: enabled only, per-exit/per-blocker/vpn_all sets.
    recs = {
        "02:00:00:00:00:02": {"mac": "02:00:00:00:00:02", "label": "", "exit": "de",
                              "blocker": "adguard", "enabled": True},
        "02:00:00:00:00:03": {"mac": "02:00:00:00:00:03", "label": "", "exit": "nl",
                              "blocker": "none", "enabled": False},
    }
    cmds = "".join(set_commands(recs))
    # Dynamic exits only flush sets that exist in the kernel.
    assert "vpn_de" not in cmds
    ENSURED_DYNAMIC.add("de")
    cmds = "".join(set_commands(recs))
    assert "add element inet lan_vpn vpn_de { 02:00:00:00:00:02 }" in cmds
    ENSURED_DYNAMIC.discard("de")
    assert "02:00:00:00:00:03" not in cmds  # disabled device in no set
    assert "flush set inet lan_vpn vpn_all\nadd element inet lan_vpn vpn_all { 02:00:00:00:00:02 }" in cmds
    assert "flush set bridge lan_vpn_dns vpn_all" in cmds

    # Lease + neighbor parsers
    leases = parse_leases("1700003600 02:00:00:10:08:02 10.8.0.2 grafana x\n"
                          "0 AA:BB:CC:DD:EE:FF 10.8.0.50 * x\n")
    assert len(leases) == 2 and leases[0]["name"] == "grafana" and leases[1]["name"] is None
    neigh = parse_neigh("10.8.0.2 dev br0 lladdr 02:00:00:10:08:02 REACHABLE\n"
                        "10.8.0.9 dev br0 FAILED\n"
                        "fd00:cafe:1::2 dev br0 lladdr 02:00:00:10:08:02 STALE\n", "br0")
    assert neigh["10.8.0.2"] == "02:00:00:10:08:02" and "10.8.0.9" not in neigh
    # Dev-filtered output carries no "dev ..." token.
    neigh2 = parse_neigh("10.8.0.2 lladdr 02:00:00:10:08:02 REACHABLE\n"
                         "10.8.0.9 FAILED\n", "br0")
    assert neigh2 == {"10.8.0.2": "02:00:00:10:08:02"}, neigh2

    # wg dump parser
    now = 1700000000
    dump = ("priv\tpub\t51820\t0x0\n"
            "peer1\t(none)\t1.2.3.4:51820\t0.0.0.0/0\t%d\t1000\t2000\t25\n" % (now - 42))
    st = parse_wg_dump(dump, "wg-lan", now)
    assert st["up"] and st["state"] == "up" and st["handshakeAgeSec"] == 42
    assert st["endpoint"] == "1.2.3.4:51820" and st["rxBytes"] == 1000 and st["listenPort"] == 51820
    stale = parse_wg_dump(dump.replace(str(now - 42), str(now - 9999)), "wg-lan", now)
    assert stale["state"] == "stale" and stale["up"]
    down = parse_wg_dump("priv\tpub\t51820\t0x0\n", "wg-lan", now)
    assert not down["up"] and down["state"] == "down"
    assert parse_wg_dump("", "wg-lan", now)["state"] == "down"

    # Identity: last XFF entry is Caddy's observed peer.
    assert client_ip({"X-Forwarded-For": "6.6.6.6, 10.8.0.2"}) == "10.8.0.2"
    assert client_ip({"X-Forwarded-For": "bogus"}) is None
    assert client_ip({}) is None
    me = {"admin": False, "ownMacs": ["02:00:00:00:00:02"]}
    assert authorized(me, "02:00:00:00:00:02") and not authorized(me, "02:00:00:00:00:03")
    assert authorized({"admin": True, "ownMacs": []}, "02:00:00:00:00:03")

    # Label sanitizing strips controls/markup-risk whitespace runs.
    assert sanitize_label("  Mein\t Handy </b> ") == "Mein Handy </b>"
    assert sanitize_label("x" * 100) == "x" * 40

    print("lan-vpn selftest: OK")
    return 0


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("load", "unload", "serve", "selftest"):
        print("usage: lan-vpn.py {load|unload|serve|selftest}", file=sys.stderr)
        return 2
    if sys.argv[1] == "selftest":
        return selftest()
    if sys.argv[1] == "load":
        with locked():
            records = selected()
            nft(Path(os.environ["LAN_VPN_RULES"]).read_text())
            # Tables were just recreated: dynamic sets/rules are gone,
            # recreate infrastructure for countries in use, then fill
            # all sets, then bring tunnels up (best effort, fail-closed
            # via routeless tables when a tunnel cannot start).
            ENSURED_DYNAMIC.clear()
            for exit_id in sorted({r["exit"] for r in records.values() if r["enabled"]}):
                if exit_id not in STATIC_IDS and not ensure_infra(exit_id):
                    print(f"lan-vpn: load: infra for {exit_id} failed", file=sys.stderr)
            nft("".join(set_commands(records)))
            for exit_id in sorted({r["exit"] for r in records.values() if r["enabled"]}):
                if exit_id not in STATIC_IDS:
                    ensure_tunnel_up(exit_id)
    elif sys.argv[1] == "unload":
        with locked():
            nft("destroy table inet lan_vpn\ndestroy table bridge lan_vpn_dns\n")
    elif sys.argv[1] == "serve":
        probe_sets()
        with UnixStreamServer("", Handler, bind_and_activate=False) as server:
            server.socket.close()
            server.socket = socket.socket(fileno=3)  # systemd socket activation
            server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
