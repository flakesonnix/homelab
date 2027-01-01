#!/usr/bin/env python3
"""phone: WebUI + WebSIP for the mireo Asterisk PBX (stdlib only).

Loopback HTTP server (put Caddy + ldap-guard in front, see
modules/nixos/phone-webui.nix):

  /                 single-page UI: Übersicht (live Asterisk status via
                    the CLI socket), Nebenstellen, WebSIP softphone
                    (JsSIP in the browser over wss://.../ws), Fax
                    (inbox downloads + PDF upload into the fax outbox
                    the asterisk fax-poller drains), Anruflog (CDR CSV)
  /jssip.min.js     JsSIP bundle (pkgs/jssip, served from the store)
  /api/config       {wsUrl, sipHost} for the WebSIP client
  /api/status       {version, endpoints[], registrations[], channels[]}
  /api/extensions   [{name, extension, webRtc}] (rendered by Nix)
  /api/fax          {inbox[], outbox[], queued[]}
  /api/fax/download?dir=<inbox|outbox|queued>&file=<basename>
  POST /api/fax/send  {number, filename, b64} -> outbox/<number>__<name>.pdf
  /api/cdr?limit=N  last N CDR rows (newest first)

Runs as the asterisk user (CLI socket + fax spool access). Passwords
never pass through this server: the WebSIP login form sends the SIP
password straight from the browser to Asterisk via JsSIP digest auth.

Modes:
  server (default)  HTTP on --listen/--port
  --selftest        offline unit tests of the parsers + fax spool logic
"""

from __future__ import annotations

import argparse
import base64
import csv
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MAX_PDF_BYTES = 10 * 1024 * 1024
MAX_BODY_BYTES = 15 * 1024 * 1024
FAX_NUMBER_RE = re.compile(r"^\+?[0-9]{3,20}$")
FAX_SUFFIXES = {".pdf", ".tif", ".tiff", ".txt"}
FAX_DIRS = ("inbox", "outbox", "queued")


# ---------------------------------------------------------------- parsers

def parse_endpoints(text: str) -> list[dict]:
    """Parse `pjsip show endpoints` (Asterisk 22 CLI format)."""
    endpoints: list[dict] = []
    current: dict | None = None
    for line in text.splitlines():
        m = re.match(r"Endpoint:\s+(\S+)\s+(.*)$", line)
        if m:
            rest = m.group(2)
            # Status is the free-text column after the name ("Not in use",
            # "In use", "Unavailable", "Unreachable", ...); the trailing
            # "N of inf" / "N of N" counters are not part of it.
            status = re.sub(r"\s+\d+\s+of\s+(inf|\d+)\s*$", "", rest).strip()
            current = {
                "name": m.group(1),
                "status": status or "unknown",
                "contacts": [],
            }
            endpoints.append(current)
            continue
        m = re.match(r"\s+Contact:\s+(\S+)(?:\s+.*Expires:\s+(\S+))?", line)
        if m and current is not None:
            current["contacts"].append(
                {"uri": m.group(1), "expires": m.group(2) or ""}
            )
    return endpoints


def parse_registrations(text: str) -> list[dict]:
    """Parse `pjsip show registrations`: name + State line per object."""
    registrations: list[dict] = []
    current: dict | None = None
    for line in text.splitlines():
        m = re.match(r"\s*Registration:\s+(\S+)", line)
        if m:
            current = {"name": m.group(1), "status": "unknown"}
            registrations.append(current)
            continue
        m = re.match(r"\s+Status:\s+(\S+)", line)
        if m and current is not None:
            current["status"] = m.group(1)
    return registrations


def parse_channels(text: str) -> list[dict]:
    """Parse `core show channels`: keep the leading columns per channel."""
    channels: list[dict] = []
    for line in text.splitlines():
        m = re.match(r"^(\S+)\s+(\S+@\S+)\s+(.*)$", line)
        if not m or m.group(1) == "Channel":
            continue
        # Column 4-ish is the channel state (Up, Ringing, Down, ...).
        words = m.group(3).split()
        state = next(
            (
                w
                for w in words
                if w
                in {
                    "Up",
                    "Ringing",
                    "Ring",
                    "Down",
                    "Busy",
                    "Hold",
                    "Queued",
                    "Pre-ring",
                }
            ),
            "",
        )
        channels.append(
            {"channel": m.group(1), "context": m.group(2), "state": state}
        )
    return channels


CDR_FIELDS = [
    "accountcode",
    "src",
    "dst",
    "dtime",
    "duration",
    "billsec",
    "disposition",
    "amaflags",
    "uniqueid",
    "userfield",
]


def parse_cdr(text: str, limit: int = 100) -> list[dict]:
    rows: list[dict] = []
    for row in csv.reader(io.StringIO(text)):
        if not row or len(row) < len(CDR_FIELDS):
            continue
        rec = dict(zip(CDR_FIELDS, row))
        rows.append(
            {
                "src": rec["src"],
                "dst": rec["dst"],
                "time": rec["dtime"],
                "duration": rec["duration"],
                "billsec": rec["billsec"],
                "disposition": rec["disposition"],
            }
        )
    return list(reversed(rows[-limit:]))


def read_cdr(path: str, limit: int = 100) -> list[dict]:
    p = Path(path)
    if not p.is_file():
        return []
    try:
        size = p.stat().st_size
        with p.open("rb") as fh:
            if size > 4 * 1024 * 1024:
                fh.seek(size - 4 * 1024 * 1024)
                fh.readline()  # drop partial first line
            text = fh.read().decode("utf-8", "replace")
    except OSError:
        return []
    return parse_cdr(text, limit)


# --------------------------------------------------------------------- fax

def sanitize_fax_filename(name: str) -> str | None:
    """Basename-only PDF name, or None if unusable. Path separators and
    anything outside [A-Za-z0-9._-] are flattened (never traversed)."""
    base = Path(name.replace("\\", "/")).name.strip()
    base = re.sub(r"[^A-Za-z0-9._-]+", "_", base)
    base = base.lstrip(".")
    if not base.lower().endswith(".pdf") or base == ".pdf":
        return None
    return base


def write_fax(outbox: str, number: str, filename: str, data: bytes) -> str:
    """Validate + spool one outbound fax PDF. Returns the spool filename
    (<number>__<name>.pdf, the fax-poller contract). Raises ValueError
    with a user-facing message on bad input."""
    if not FAX_NUMBER_RE.match(number or ""):
        raise ValueError("Ungültige Faxnummer (3-20 Ziffern, optional +).")
    clean = sanitize_fax_filename(filename or "")
    if clean is None:
        raise ValueError("Dateiname muss eine .pdf-Datei sein.")
    if not data:
        raise ValueError("Datei ist leer.")
    if len(data) > MAX_PDF_BYTES:
        raise ValueError("PDF zu groß (max. 10 MiB).")
    if not data.startswith(b"%PDF-"):
        raise ValueError("Keine gültige PDF-Datei (%PDF-Kopf fehlt).")
    target_name = f"{number}__{clean}"
    out = Path(outbox)
    out.mkdir(parents=True, exist_ok=True)
    target = out / target_name
    if target.exists():
        stamp = time.strftime("%H%M%S")
        target_name = f"{number}__{stamp}-{clean}"
        target = out / target_name
    tmp = out / f".tmp-{os.getpid()}-{int(time.time() * 1000)}"
    tmp.write_bytes(data)
    os.replace(tmp, target)
    return target_name


def fax_listing(dirs: dict[str, str]) -> dict[str, list[dict]]:
    result: dict[str, list[dict]] = {}
    for label in FAX_DIRS:
        directory = Path(dirs.get(label, ""))
        items: dict[str, dict] = {}
        if directory.is_dir():
            for entry in sorted(directory.iterdir(), key=lambda e: e.name):
                if not entry.is_file() or entry.name.startswith(".tmp-"):
                    continue
                if label == "inbox":
                    key = entry.name.rsplit(".", 1)[0]
                    slot = items.setdefault(
                        key,
                        {
                            "name": key,
                            "files": [],
                            "mtime": 0,
                        },
                    )
                    slot["files"].append(
                        {
                            "name": entry.name,
                            "size": entry.stat().st_size,
                            "mtime": int(entry.stat().st_mtime),
                        }
                    )
                    slot["mtime"] = max(slot["mtime"], int(entry.stat().st_mtime))
                else:
                    items[entry.name] = {
                        "name": entry.name,
                        "files": [
                            {
                                "name": entry.name,
                                "size": entry.stat().st_size,
                                "mtime": int(entry.stat().st_mtime),
                            }
                        ],
                        "mtime": int(entry.stat().st_mtime),
                    }
        result[label] = sorted(
            items.values(), key=lambda i: i["mtime"], reverse=True
        )[:100]
    return result


def resolve_fax_download(dirs: dict[str, str], label: str, name: str) -> Path | None:
    if label not in FAX_DIRS or not name:
        return None
    if Path(name).name != name or name in (".", ".."):
        return None
    if Path(name).suffix.lower() not in FAX_SUFFIXES:
        return None
    base = Path(dirs.get(label, "")).resolve()
    candidate = (base / name).resolve()
    if candidate.parent != base or not candidate.is_file():
        return None
    return candidate


# ------------------------------------------------------------------- server

class PhoneServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.cfg: dict = {}
        self._status_cache: tuple[float, dict] = (0.0, {})
        self._status_lock = threading.Lock()

    def run_cli(self, command: str) -> str:
        binary = self.cfg.get("asterisk_bin", "asterisk")
        try:
            proc = subprocess.run(
                [binary, "-rx", command],
                capture_output=True,
                text=True,
                timeout=8,
            )
            return proc.stdout or ""
        except (OSError, subprocess.TimeoutExpired):
            return ""

    def status(self) -> dict:
        now = time.time()
        with self._status_lock:
            cached_at, cached = self._status_cache
            if now - cached_at < 2.0 and cached:
                return cached
        version = self.run_cli("core show version").strip().splitlines()
        endpoints = parse_endpoints(self.run_cli("pjsip show endpoints"))
        registrations = parse_registrations(
            self.run_cli("pjsip show registrations")
        )
        channels = parse_channels(self.run_cli("core show channels"))
        ok = bool(endpoints or version)
        data = {
            "ok": ok,
            "version": version[0] if version else "",
            "endpoints": endpoints,
            "registrations": registrations,
            "channels": channels,
            "generatedAt": int(now),
        }
        with self._status_lock:
            self._status_cache = (now, data)
        return data


INDEX_HTML = r"""<!doctype html>
<html lang="de"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Telefonanlage mireo</title>
<style>
:root{--bg:#0d1117;--card:#161b22;--line:#30363d;--tx:#e6edf3;--mut:#8b949e;--acc:#58a6ff;--ok:#3fb950;--warn:#d29922;--bad:#f85149}
*{box-sizing:border-box}body{margin:0;font:15px/1.45 system-ui,sans-serif;background:var(--bg);color:var(--tx)}
header{display:flex;align-items:center;gap:.7rem;padding:.9rem 1.2rem;border-bottom:1px solid var(--line)}
header h1{font-size:1.15rem;margin:0}.pill{margin-left:auto;padding:.15rem .6rem;border-radius:99px;border:1px solid var(--line);font-size:.8rem;color:var(--mut)}
.pill.ok{color:var(--ok);border-color:var(--ok)}.pill.bad{color:var(--bad);border-color:var(--bad)}
nav{display:flex;gap:.3rem;padding:.6rem 1.2rem 0;flex-wrap:wrap}
nav button{background:none;border:1px solid var(--line);border-bottom:none;color:var(--mut);padding:.45rem .9rem;border-radius:.5rem .5rem 0 0;cursor:pointer;font:inherit}
nav button.on{background:var(--card);color:var(--tx);border-color:var(--acc)}
main{padding:1rem 1.2rem 2rem;max-width:1100px;margin:auto}
section{display:none;background:var(--card);border:1px solid var(--line);border-radius:.6rem;padding:1rem}
section.on{display:block}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:.7rem;margin-bottom:1rem}
.card{background:var(--bg);border:1px solid var(--line);border-radius:.5rem;padding:.7rem}
.card b{display:block;font-size:1.5rem}.card span{color:var(--mut);font-size:.8rem}
table{width:100%;border-collapse:collapse;font-size:.9rem}th,td{text-align:left;padding:.35rem .5rem;border-bottom:1px solid var(--line)}
th{color:var(--mut);font-weight:600}.dot{display:inline-block;width:.6rem;height:.6rem;border-radius:50%;background:var(--bad);margin-right:.4rem}
.dot.ok{background:var(--ok)}.dot.warn{background:var(--warn)}
input,select,button.btn{font:inherit;background:var(--bg);color:var(--tx);border:1px solid var(--line);border-radius:.45rem;padding:.45rem .7rem}
button.btn{cursor:pointer}button.btn.primary{background:var(--acc);color:#fff;border-color:var(--acc)}
button.btn.danger{border-color:var(--bad);color:var(--bad)}button:disabled{opacity:.45;cursor:default}
.row{display:flex;gap:.6rem;flex-wrap:wrap;align-items:center;margin:.6rem 0}
label{color:var(--mut);font-size:.85rem}.mut{color:var(--mut);font-size:.85rem}
#sipState{font-weight:600}.pad{display:grid;grid-template-columns:repeat(3,4.2rem);gap:.4rem;margin:.6rem 0}
.pad button.attn{animation:pulse 1s infinite}@keyframes pulse{50%{background:var(--warn);color:#000}}
#incoming{display:none;border:1px solid var(--warn);border-radius:.5rem;padding:.7rem;margin:.6rem 0}
a{color:var(--acc)}.err{color:var(--bad)}code{background:var(--bg);padding:.05rem .3rem;border-radius:.3rem}
</style></head><body>
<header><span style="font-size:1.3rem">☎</span><h1>Telefonanlage mireo</h1>
<span id="astPill" class="pill">Asterisk …</span></header>
<nav>
<button data-tab="home" class="on">Übersicht</button>
<button data-tab="ext">Nebenstellen</button>
<button data-tab="sip">WebSIP</button>
<button data-tab="fax">Fax</button>
<button data-tab="cdr">Anruflog</button>
</nav><main>

<section id="tab-home" class="on">
<div class="cards">
<div class="card"><b id="stExt">–</b><span>Nebenstellen online</span></div>
<div class="card"><b id="stReg">–</b><span>Trunk-Registrierungen</span></div>
<div class="card"><b id="stCh">–</b><span>Aktive Kanäle</span></div>
<div class="card"><b id="stFax">–</b><span>Faxe im Eingang</span></div>
</div>
<p class="mut" id="stVer"></p>
<h3>Endpunkte</h3><div id="epTable" class="mut">Lade …</div>
<h3>Registrierungen</h3><div id="regTable" class="mut">Lade …</div>
<h3>Kanäle</h3><div id="chTable" class="mut">Lade …</div>
</section>

<section id="tab-ext">
<div id="extTable" class="mut">Lade …</div>
<p class="mut">Softphones/IP-Telefone registrieren sich per SIP (UDP 5060) an
<code>phone.home.arpa</code> — im LAN ohne weitere Ports. Trunk-Rufnummern und
Amts-Routen stehen in der Nix-Konfiguration (<code>services.voip</code>).</p>
</section>

<section id="tab-sip">
<p id="sipState">Nicht verbunden</p>
<div class="row"><label>Nebenstelle
<select id="sipUser"></select></label>
<label>Passwort <input id="sipPass" type="password" autocomplete="current-password"></label>
<button class="btn primary" id="sipConnect">Verbinden</button>
<button class="btn danger" id="sipDisconnect" disabled>Trennen</button></div>
<div id="incoming"><b id="incFrom">Anruf …</b>
<div class="row"><button class="btn primary" id="incAccept">Annehmen</button>
<button class="btn danger" id="incReject">Ablehnen</button></div></div>
<div class="row"><label>Nummer/Durchwahl <input id="dialNum" inputmode="tel" placeholder="z. B. 1001 oder 0310"></label>
<button class="btn primary" id="dialBtn" disabled>📞 Anrufen</button>
<button class="btn danger" id="hangBtn" disabled>Auflegen</button>
<button class="btn" id="muteBtn" disabled>Mikrofon stummschalten</button></div>
<div class="pad" id="pad"></div>
<p class="mut">WebSIP ist ein Softphone im Browser (JsSIP/WebRTC über
<code>wss://phone.home.arpa/ws</code>). Erlaubte Nebenstellen können sich hier
mit ihrem SIP-Passwort anmelden — das Passwort verlässt den Browser nicht
(keine Server-Speicherung). Beim ersten Anruf fragt der Browser nach dem
Mikrofon.</p><p class="err" id="sipErr"></p>
<audio id="remoteAudio" autoplay></audio>
</section>

<section id="tab-fax">
<h3>Fax senden</h3>
<div class="row"><label>Zielnummer <input id="faxNum" inputmode="tel" placeholder="+4930… oder 6983"></label>
<label>PDF <input id="faxFile" type="file" accept="application/pdf,.pdf"></label>
<button class="btn primary" id="faxSendBtn">Senden</button></div>
<p class="mut" id="faxMsg"></p>
<h3>Eingang</h3><div id="faxIn" class="mut">Lade …</div>
<h3>Ausgang / Warteschlange</h3><div id="faxOut" class="mut">Lade …</div>
<p class="mut">Gesendete PDFs landen in der Fax-Outbox; der Poller auf mireo
wandelt sie in ein G3-Fax um und wählt über den Fax-Trunk. Eingehende Faxe
werden als PDF/TIFF in der Inbox abgelegt.</p>
</section>

<section id="tab-cdr"><div id="cdrTable" class="mut">Lade …</div></section>
</main>
<script src="/jssip.min.js"></script>
<script>
const $=id=>document.getElementById(id);
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const fmtT=ts=>ts?new Date(ts*1000).toLocaleString("de-DE"):"";
document.querySelectorAll("nav button").forEach(b=>b.onclick=()=>{
 document.querySelectorAll("nav button").forEach(x=>x.classList.toggle("on",x===b));
 document.querySelectorAll("section").forEach(s=>s.classList.toggle("on",s.id==="tab-"+b.dataset.tab));
 if(b.dataset.tab==="cdr")loadCdr(); if(b.dataset.tab==="fax")loadFax();
});
let extensions=[],statusCache=null;
function endpointMap(){const m={};(statusCache?.endpoints||[]).forEach(e=>m[e.name]=e);return m}
function online(e){return e&&!/unavailable|unreachable/i.test(e.status)}
async function loadStatus(){
 try{statusCache=await(await fetch("/api/status")).json()}catch(e){statusCache={ok:false,endpoints:[],registrations:[],channels:[]}}
 const ep=statusCache.endpoints||[],reg=statusCache.registrations||[],ch=statusCache.channels||[];
 const pill=$("astPill");pill.textContent=statusCache.ok?("Asterisk läuft"):"Asterisk offline";
 pill.className="pill "+(statusCache.ok?"ok":"bad");
 $("stVer").textContent=statusCache.version||"";
 $("stExt").textContent=ep.filter(online).length+" / "+ep.length;
 $("stReg").textContent=reg.filter(r=>/registered/i.test(r.status)).length+" / "+reg.length;
 $("stCh").textContent=ch.length;
 const rows=ep.map(e=>`<tr><td><span class="dot ${online(e)?"ok":""}"></span>${esc(e.name)}</td><td>${esc(e.status)}</td><td>${esc((e.contacts||[]).map(c=>c.uri).join("<br>")||"—")}</td></tr>`).join("");
 $("epTable").innerHTML=ep.length?`<table><tr><th>Endpunkt</th><th>Status</th><th>Kontakt</th></tr>${rows}</table>`:'<p class="err">Keine Endpunkte (Asterisk aus oder keine Nebenstellen).</p>';
 $("regTable").innerHTML=reg.length?`<table><tr><th>Trunk</th><th>Status</th></tr>${reg.map(r=>`<tr><td>${esc(r.name)}</td><td>${esc(r.status)}</td></tr>`).join("")}</table>`:'<p class="mut">Keine Trunks registriert.</p>';
 $("chTable").innerHTML=ch.length?`<table><tr><th>Kanal</th><th>Kontext</th><th>Status</th></tr>${ch.map(c=>`<tr><td>${esc(c.channel)}</td><td>${esc(c.context)}</td><td>${esc(c.state)}</td></tr>`).join("")}</table>`:'<p class="mut">Keine aktiven Kanäle.</p>';
 renderExt();
}
function renderExt(){
 const m=endpointMap();
 $("extTable").innerHTML=`<table><tr><th>Name</th><th>Durchwahl</th><th>Status</th><th>WebSIP</th></tr>`+
 extensions.map(x=>{const e=m[x.name];const on=online(e);
  return `<tr><td><span class="dot ${on?"ok":""}"></span>${esc(x.name)}</td><td>${esc(x.extension)}</td><td>${e?esc(e.status):"—"}</td><td>${x.webRtc?"✔ Browser":"—"}</td></tr>`}).join("")+"</table>";
}
async function loadFax(){
 try{const f=await(await fetch("/api/fax")).json();
  $("stFax").textContent=f.inbox.length;
  const dl=(d,n)=>`<a href="/api/fax/download?dir=${d}&file=${encodeURIComponent(n)}">${esc(n)}</a>`;
  $("faxIn").innerHTML=f.inbox.length?`<table><tr><th>Fax</th><th>Von/Zeit</th><th>Dateien</th></tr>`+f.inbox.map(i=>`<tr><td>${esc(i.name)}</td><td>${fmtT(i.mtime)}</td><td>${i.files.map(x=>dl("inbox",x.name)).join(" · ")}</td></tr>`).join("")+"</table>":'<p class="mut">Keine Faxe im Eingang.</p>';
  const list=(a,d)=>a.length?`<table><tr><th>Datei</th><th>Zeit</th></tr>`+a.map(i=>`<tr><td>${dl(d,i.name)}</td><td>${fmtT(i.mtime)}</td></tr>`).join("")+"</table>":'<p class="mut">Leer.</p>';
  $("faxOut").innerHTML=list(f.outbox,"outbox")+list(f.queued,"queued");
 }catch(e){$("faxIn").textContent="Fax-API nicht erreichbar."}
}
async function loadCdr(){
 try{const c=await(await fetch("/api/cdr?limit=100")).json();
  $("cdrTable").innerHTML=c.length?`<table><tr><th>Zeit</th><th>Von</th><th>Nach</th><th>Dauer</th><th>Status</th></tr>`+c.map(r=>`<tr><td>${esc(r.time)}</td><td>${esc(r.src)}</td><td>${esc(r.dst)}</td><td>${esc(r.billsec)}s</td><td>${esc(r.disposition)}</td></tr>`).join("")+"</table>":'<p class="mut">Keine Anrufe im CDR.</p>';
 }catch(e){$("cdrTable").textContent="CDR nicht ladbar."}
}
// ---- WebSIP (JsSIP) ----
let ua=null,session=null,sipCfg=null;
function sipLog(msg){$("sipState").textContent=msg}
function setCallUI(on){
 $("hangBtn").disabled=!on;$("muteBtn").disabled=!on;$("dialBtn").disabled=!on;
 document.querySelectorAll("#pad button").forEach(b=>b.disabled=!on);
}
function bindSession(s){
 session=s;
 s.on("peerconnection",e=>{try{$("remoteAudio").srcObject=e.peerconnection.getRemoteStreams()[0]}catch(_){}});
 s.on("accepted",()=>{sipLog("Verbunden — Gespräch läuft");setCallUI(true)});
 s.on("ended",()=>{sipLog(ua?"Verbunden (registriert)":"Nicht verbunden");session=null;setCallUI(false);$("incoming").style.display="none"});
 s.on("failed",e=>{sipLog("Anruf fehlgeschlagen"+(e&&e.cause?": "+e.cause:""));session=null;setCallUI(false);$("incoming").style.display="none";if(ua)setCallUI(false)});
 s.on("confirmed",()=>setCallUI(true));
}
$("sipConnect").onclick=async()=>{
 $("sipErr").textContent="";
 if(typeof JsSIP==="undefined"){$("sipErr").textContent="JsSIP wurde nicht geladen (/jssip.min.js fehlt).";return}
 if(!sipCfg)sipCfg=await(await fetch("/api/config")).json();
 const user=$("sipUser").value,pass=$("sipPass").value;
 if(!pass){$("sipErr").textContent="Passwort fehlt.";return}
 sipLog("Registriere …");
 const socket=new JsSIP.WebSocketInterface(sipCfg.wsUrl);
 ua=new JsSIP.UA({sockets:[socket],uri:`sip:${user}@${sipCfg.sipHost}`,
  authorization_user:user,password:pass,register:true,session_timers:false,
  display_name:user});
 ua.on("registered",()=>{sipLog("Verbunden als "+user);$("sipConnect").disabled=true;$("hangBtn").disabled=true;$("dialBtn").disabled=false;$("sipDisconnect").disabled=false});
 ua.on("unregistered",()=>{sipLog("Abgemeldet");$("sipConnect").disabled=false;$("sipDisconnect").disabled=true;setCallUI(false);if(session){session.terminate();session=null}});
 ua.on("registrationFailed",e=>{$("sipErr").textContent="Registrierung fehlgeschlagen: "+((e&&e.cause)||"falsches Passwort?");sipLog("Nicht verbunden")});
 ua.on("newRTCSession",e=>{
   bindSession(e.session);
   if(e.originator==="remote"){
     $("incFrom").textContent="Eingehender Anruf"+(e.session.remote_identity?": "+e.session.remote_identity.uri.user+" ("+e.session.remote_identity.display_name+")":"");
     $("incoming").style.display="block";sipLog("Eingehender Anruf …");
     $("incAccept").onclick=()=>{$("incoming").style.display="none";e.session.answer({mediaConstraints:{audio:true,video:false}})};
     $("incReject").onclick=()=>{e.session.terminate()};
   }
 });
 ua.start();
};
$("sipDisconnect").onclick=()=>{if(ua){ua.stop();}};
$("dialBtn").onclick=()=>{
 const num=$("dialNum").value.trim();if(!ua||!num)return;
 sipLog("Wähle "+num+" …");
 const s=ua.call(`sip:${num}@${sipCfg.sipHost}`,{mediaConstraints:{audio:true,video:false},
  rtcOfferConstraints:{offerToReceiveAudio:true,offerToReceiveVideo:false}});
 bindSession(s);
};
$("hangBtn").onclick=()=>{if(session)session.terminate()};
$("muteBtn").onclick=e=>{
 if(!session)return;let muted=false;
 session.connection.getLocalStreams().forEach(t=>t.getAudioTracks().forEach(tr=>{tr.enabled=!tr.enabled;muted=!tr.enabled}));
 e.target.textContent=muted?"Mikrofon stumm — tippen zum Aktivieren":"Mikrofon stummschalten";
};
["1","2","3","4","5","6","7","8","9","*","0","#"].forEach(d=>{
 const b=document.createElement("button");b.className="btn";b.textContent=d;b.disabled=true;
 b.onclick=()=>{if(session)session.sendDTMF(d)};$("pad").appendChild(b);
});
// ---- Fax senden ----
$("faxSendBtn").onclick=async()=>{
 const f=$("faxFile").files[0],num=$("faxNum").value.trim();
 $("faxMsg").textContent="";
 if(!f){$("faxMsg").textContent="Bitte eine PDF-Datei wählen.";return}
 const b64=await new Promise(res=>{const r=new FileReader();r.onload=()=>res(r.result.split(",")[1]);r.readAsDataURL(f)});
 try{
  const resp=await fetch("/api/fax/send",{method:"POST",headers:{"Content-Type":"application/json"},
   body:JSON.stringify({number:num,filename:f.name,b64})});
  const j=await resp.json();
  $("faxMsg").textContent=resp.ok?("In Fax-Ausgang eingereiht: "+j.queuedAs):(j.error||"Fehler");
  $("faxMsg").className=resp.ok?"":"err";loadFax();
 }catch(e){$("faxMsg").textContent="Senden fehlgeschlagen.";$("faxMsg").className="err"}
};
// ---- boot ----
(async()=>{
 try{extensions=await(await fetch("/api/extensions")).json()}catch(_){extensions=[]}
 sipCfg=await(await fetch("/api/config")).json().catch(()=>null);
 $("sipUser").innerHTML=extensions.filter(x=>x.webRtc).map(x=>`<option value="${esc(x.name)}">${esc(x.name)} (${esc(x.extension)})</option>`).join("")||extensions.map(x=>`<option value="${esc(x.name)}">${esc(x.name)} (${esc(x.extension)})</option>`).join("");
 loadStatus();loadFax();setInterval(loadStatus,5000);
})();
</script></body></html>
"""


class Handler(BaseHTTPRequestHandler):
    server_version = "phone-webui"

    def log_message(self, fmt, *args):  # quiet; journald gets real errors
        if self.path != "/api/status":
            super().log_message(fmt, *args)

    # -- helpers ------------------------------------------------------
    def send_bytes(self, code, body: bytes, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_json(self, code, obj):
        self.send_bytes(code, json.dumps(obj, ensure_ascii=False).encode())

    def do_GET(self):
        server: PhoneServer = self.server  # type: ignore[assignment]
        path = self.path.split("?", 1)[0]
        query = self.path[len(path) + 1 :] if "?" in self.path else ""
        params = dict(
            kv.split("=", 1) if "=" in kv else (kv, "")
            for kv in query.split("&")
            if kv
        )
        from urllib.parse import unquote

        params = {k: unquote(v) for k, v in params.items()}

        if path == "/":
            return self.send_bytes(200, INDEX_HTML.encode(), "text/html; charset=utf-8")
        if path == "/jssip.min.js":
            js_path = server.cfg.get("jssip_js", "")
            if js_path and Path(js_path).is_file():
                return self.send_bytes(
                    200, Path(js_path).read_bytes(), "application/javascript"
                )
            return self.send_json(404, {"error": "JsSIP bundle not configured"})
        if path == "/healthz":
            return self.send_bytes(200, b"ok\n", "text/plain")
        if path == "/api/config":
            return self.send_json(
                200,
                {
                    "sipHost": server.cfg.get("sip_host", "phone.home.arpa"),
                    "wsUrl": server.cfg.get("ws_url", "wss://phone.home.arpa/ws"),
                },
            )
        if path == "/api/status":
            return self.send_json(200, server.status())
        if path == "/api/extensions":
            ext_path = server.cfg.get("extensions_json", "")
            data = []
            if ext_path and Path(ext_path).is_file():
                try:
                    data = json.loads(Path(ext_path).read_text())
                except (OSError, json.JSONDecodeError):
                    data = []
            return self.send_json(200, data)
        if path == "/api/fax":
            return self.send_json(200, fax_listing(server.cfg["fax_dirs"]))
        if path == "/api/fax/download":
            target = resolve_fax_download(
                server.cfg["fax_dirs"],
                params.get("dir", ""),
                params.get("file", ""),
            )
            if target is None:
                return self.send_json(404, {"error": "not found"})
            ctype = {
                ".pdf": "application/pdf",
                ".tif": "image/tiff",
                ".tiff": "image/tiff",
                ".txt": "text/plain; charset=utf-8",
            }.get(target.suffix.lower(), "application/octet-stream")
            return self.send_bytes(200, target.read_bytes(), ctype)
        if path == "/api/cdr":
            try:
                limit = min(int(params.get("limit", "100")), 500)
            except ValueError:
                limit = 100
            return self.send_json(
                200, read_cdr(server.cfg.get("cdr_file", ""), limit)
            )
        return self.send_json(404, {"error": "not found"})

    def do_POST(self):
        server: PhoneServer = self.server  # type: ignore[assignment]
        path = self.path.split("?", 1)[0]
        if path != "/api/fax/send":
            return self.send_json(404, {"error": "not found"})
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if length <= 0 or length > MAX_BODY_BYTES:
            return self.send_json(400, {"error": "Ungültige Request-Größe."})
        try:
            payload = json.loads(self.rfile.read(length))
            data = base64.b64decode(payload.get("b64", ""), validate=True)
        except (ValueError, json.JSONDecodeError):
            return self.send_json(400, {"error": "Ungültiges JSON/Base64."})
        try:
            name = write_fax(
                server.cfg["fax_dirs"]["outbox"],
                str(payload.get("number", "")),
                str(payload.get("filename", "")),
                data,
            )
        except ValueError as exc:
            return self.send_json(400, {"error": str(exc)})
        except OSError as exc:
            return self.send_json(500, {"error": f"Fax-Outbox nicht schreibbar: {exc}"})
        return self.send_json(201, {"queuedAs": name})


# ------------------------------------------------------------------ selftest

def selftest() -> int:
    endpoints = parse_endpoints(
        "Endpoint:  lucy                                          Not in use    0 of inf\n"
        "  InAuth: lucy/lucy\n"
        "  Aor:  lucy                                             1\n"
        "    Contact:  lucy/sip:lucy@10.8.0.176:5060;transport=udp  abc Expires:     297\n"
        "Endpoint:  fax                                           Unavailable    0 of inf\n"
    )
    assert endpoints[0]["name"] == "lucy" and endpoints[0]["status"] == "Not in use"
    assert endpoints[0]["contacts"][0]["expires"] == "297"
    assert endpoints[1]["status"] == "Unavailable"

    regs = parse_registrations(
        "Registration: eventphone/sip:hg.eventphone.de\n"
        "  Status: Registered            Expires: 1675\n"
    )
    assert regs[0]["status"] == "Registered"

    chans = parse_channels(
        "Channel              Location             State   Application(Data)             \n"
        "PJSIP/lucy-00000001  1001@from-internal   Up      Dial(PJSIP/eventphone,30)       \n"
    )
    assert chans[0]["channel"] == "PJSIP/lucy-00000001" and chans[0]["state"] == "Up"

    cdr = parse_cdr(
        ",1001,999,2026-12-31 12:00:00,5,4,ANSWERED,DOCUMENTATION,1700.1,\n"
    )
    assert cdr[0]["src"] == "1001" and cdr[0]["dst"] == "999"

    assert sanitize_fax_filename("../../evil.pdf") == "evil.pdf"
    assert sanitize_fax_filename("doc.PDF") == "doc.PDF"
    assert sanitize_fax_filename("bild.png") is None
    assert sanitize_fax_filename("") is None

    with tempfile.TemporaryDirectory() as tmp:
        outbox = os.path.join(tmp, "outbox")
        name = write_fax(outbox, "6983", "Brief.pdf", b"%PDF-1.7 fake")
        assert name == "6983__Brief.pdf"
        assert Path(outbox, name).read_bytes().startswith(b"%PDF-")
        for bad_number, bad_name, bad_data in [
            ("../x", "a.pdf", b"%PDF-x"),
            ("123", "a.png", b"%PDF-x"),
            ("12345", "a.pdf", b"not a pdf"),
            ("12345", "a.pdf", b""),
            ("12", "a.pdf", b"%PDF-x"),
        ]:
            try:
                write_fax(outbox, bad_number, bad_name, bad_data)
                raise AssertionError(f"expected rejection: {bad_number} {bad_name}")
            except ValueError:
                pass
        # traversal download must be refused
        dirs = {"inbox": tmp, "outbox": outbox, "queued": tmp}
        assert resolve_fax_download(dirs, "inbox", "../secret.pdf") is None
        assert resolve_fax_download(dirs, "etc", "x.pdf") is None
        assert resolve_fax_download(dirs, "outbox", "6983__Brief.pdf") is not None
        listing = fax_listing(dirs)
        assert listing["outbox"][0]["name"] == "6983__Brief.pdf"
    print("phone.py selftest: ok")
    return 0


# ---------------------------------------------------------------------- main

def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--listen", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8912)
    ap.add_argument("--asterisk-bin", default="asterisk")
    ap.add_argument("--extensions-json", default="")
    ap.add_argument("--jssip-js", default="")
    ap.add_argument("--sip-host", default="phone.home.arpa")
    ap.add_argument("--ws-url", default="")
    ap.add_argument("--cdr-file", default="/var/log/asterisk/cdr-csv/Master.csv")
    ap.add_argument("--fax-inbox", default="/var/lib/asterisk/fax/inbox")
    ap.add_argument("--fax-outbox", default="/var/lib/asterisk/fax/outbox")
    ap.add_argument("--fax-queued", default="/var/lib/asterisk/fax/queued")
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args(argv)

    if args.selftest:
        return selftest()

    server = PhoneServer((args.listen, args.port), Handler)
    server.cfg = {
        "asterisk_bin": args.asterisk_bin,
        "extensions_json": args.extensions_json,
        "jssip_js": args.jssip_js,
        "sip_host": args.sip_host,
        "ws_url": args.ws_url or f"wss://{args.sip_host}/ws",
        "cdr_file": args.cdr_file,
        "fax_dirs": {
            "inbox": args.fax_inbox,
            "outbox": args.fax_outbox,
            "queued": args.fax_queued,
        },
    }
    print(f"phone-webui on http://{args.listen}:{args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
