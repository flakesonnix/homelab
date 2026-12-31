#!/usr/bin/env python3
"""opencode-webui: browser frontend for the local OpenCode service.

Proxies the OpenCode V2 HTTP API (sessions, messages, prompt,
permissions, SSE events) behind a token check so other devices in the
homelab can view coding sessions running on this host and continue
prompting into a specific session.

Stdlib only. Upstream auth/discovery: reads the Basic password from
~/.config/opencode/service.json and discovers the loopback port via
`opencode service status` (cached, rediscovered on connection loss),
so it attaches to the same shared background service the TUI uses.
"""

import argparse
import hmac
import json
import os
import queue
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
INDEX_HTML = HERE / "index.html"
MAX_BODY = 1_000_000
MAX_STR = 100_000
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
SSE_TYPES = ("session.", "permission.", "form.", "server.connected")


def log(*args):
    print("[opencode-webui]", *args, flush=True)


# ---------------------------------------------------------------- token

def load_or_create_token(explicit_file):
    env = os.environ.get("OPENCODE_WEBUI_TOKEN", "").strip()
    if env:
        return env
    cfg_home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    token_file = Path(explicit_file) if explicit_file else cfg_home / "opencode-webui" / "token"
    if token_file.is_file():
        tok = token_file.read_text().strip()
        if tok:
            return tok
    token_file.parent.mkdir(parents=True, exist_ok=True)
    try:
        token_file.parent.chmod(0o700)
    except OSError:
        pass
    tok = secrets.token_hex(32)
    token_file.write_text(tok + "\n")
    token_file.chmod(0o600)
    log(f"generated webui token at {token_file} (0600) - enter it in the browser once")
    return tok


# ---------------------------------------------------------------- upstream

class UpstreamDown(Exception):
    pass


class Upstream:
    def __init__(self, opencode_bin):
        self.bin = opencode_bin
        self._base = None
        self._password = None
        self._at = 0.0
        self._lock = threading.Lock()

    def _discover(self, force=False):
        with self._lock:
            if self._base and self._password and not force and time.time() - self._at < 15:
                return self._base, self._password
            cfg_home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
            svc_file = Path(os.environ.get("OPENCODE_SERVICE_JSON", cfg_home / "opencode" / "service.json"))
            password = json.loads(svc_file.read_text())["password"]
            base = os.environ.get("OPENCODE_BASE_URL", "").rstrip("/")
            if not base:
                out = subprocess.run(
                    [self.bin, "service", "status"],
                    capture_output=True, text=True, timeout=15, check=True,
                ).stdout
                m = re.search(r"https?://127\.0\.0\.1:\d+", out)
                if not m:
                    raise UpstreamDown(f"no service url in `opencode service status`: {out[:200]!r}")
                base = m.group(0)
            self._base, self._password, self._at = base, password, time.time()
            return base, password

    def _headers(self, password):
        raw = ("opencode:" + password).encode()
        import base64
        return {
            "authorization": "Basic " + base64.b64encode(raw).decode(),
            "accept": "application/json",
        }

    def request(self, method, path, body=None, timeout=30):
        last_err = None
        for attempt in range(2):
            try:
                base, password = self._discover(force=attempt > 0)
                data = None
                headers = self._headers(password)
                if body is not None:
                    data = json.dumps(body).encode()
                    headers["content-type"] = "application/json"
                req = urllib.request.Request(base + path, data=data, headers=headers, method=method)
                with urllib.request.urlopen(req, timeout=timeout) as resp:
                    return resp.status, json.loads(resp.read().decode() or "{}")
            except urllib.error.HTTPError as e:
                raw = e.read().decode(errors="replace")
                try:
                    return e.code, json.loads(raw)
                except json.JSONDecodeError:
                    return e.code, {"error": raw[:500]}
            except (urllib.error.URLError, TimeoutError, OSError, subprocess.SubprocessError,
                    KeyError, json.JSONDecodeError) as e:
                last_err = e
                with self._lock:
                    self._base = None
                continue
        raise UpstreamDown(str(last_err))

    def stream_events(self, on_event):
        """Follow GET /api/event forever; call on_event(data_line_str)."""
        while True:
            try:
                base, password = self._discover(force=True)
                headers = {**self._headers(password), "accept": "text/event-stream"}
                req = urllib.request.Request(base + "/api/event", headers=headers, method="GET")
                with urllib.request.urlopen(req, timeout=None) as resp:
                    for raw in resp:
                        line = raw.decode(errors="replace").strip()
                        if not line.startswith("data:"):
                            continue
                        payload = line[5:].strip()
                        try:
                            etype = json.loads(payload).get("type", "")
                        except (json.JSONDecodeError, AttributeError):
                            continue
                        if etype.startswith(SSE_TYPES):
                            on_event(payload)
            except Exception as e:  # reconnect loop; upstream may restart anytime
                log(f"event stream disconnected ({e}), retry in 2s")
                with self._lock:
                    self._base = None
                time.sleep(2)


def sanitize(obj):
    """Drop bulky/sensitive upstream internals before sending to browsers."""
    if isinstance(obj, dict):
        return {k: sanitize(v) for k, v in obj.items() if k not in ("native", "snapshot")}
    if isinstance(obj, list):
        return [sanitize(v) for v in obj]
    if isinstance(obj, str) and len(obj) > MAX_STR:
        return obj[:MAX_STR] + "…[truncated]"
    return obj


def qp(params, allowed):
    parts = []
    for key in allowed:
        vals = params.get(key)
        if vals and vals[0]:
            parts.append(f"{key}={urllib.parse.quote(vals[0], safe='')}")
    return ("?" + "&".join(parts)) if parts else ""


# ---------------------------------------------------------------- SSE hub

class Hub:
    def __init__(self):
        self._subs = set()
        self._lock = threading.Lock()

    def subscribe(self):
        q = queue.Queue(maxsize=512)
        with self._lock:
            self._subs.add(q)
        return q

    def unsubscribe(self, q):
        with self._lock:
            self._subs.discard(q)

    def publish(self, payload):
        with self._lock:
            subs = list(self._subs)
        for q in subs:
            try:
                q.put_nowait(payload)
            except queue.Full:
                pass


# ---------------------------------------------------------------- http server

class App:
    def __init__(self, upstream, token):
        self.upstream = upstream
        self.token = token
        self.hub = Hub()


def make_handler(app):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            log("%s - %s" % (self.address_string(), fmt % args))

        # ---- helpers
        def send_json(self, status, obj):
            body = json.dumps(obj, ensure_ascii=False).encode()
            self.send_response(status)
            self.send_header("content-type", "application/json; charset=utf-8")
            self.send_header("content-length", str(len(body)))
            self.send_header("x-content-type-options", "nosniff")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def authorized(self, allow_query=False):
            cand = ""
            auth = self.headers.get("authorization", "")
            if auth.lower().startswith("bearer "):
                cand = auth[7:].strip()
            if not cand:
                cand = self.headers.get("x-opencode-webui-token", "").strip()
            if not cand and allow_query:
                cand = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).get("token", [""])[0]
            return bool(cand) and hmac.compare_digest(cand, app.token)

        def read_body(self):
            n = int(self.headers.get("content-length") or 0)
            if n > MAX_BODY:
                raise ValueError("body too large")
            raw = self.rfile.read(n) if n else b""
            return json.loads(raw.decode() or "{}") if raw else {}

        def proxy(self, method, path, body=None, timeout=30, do_sanitize=False):
            try:
                status, payload = app.upstream.request(method, path, body=body, timeout=timeout)
            except UpstreamDown as e:
                self.send_json(502, {"error": f"opencode service unreachable: {e}"})
                return None
            self.send_json(status, sanitize(payload) if do_sanitize else payload)
            return status

        # ---- routing
        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            params = urllib.parse.parse_qs(parsed.query)

            if path in ("/", "/index.html"):
                try:
                    body = INDEX_HTML.read_bytes()
                except OSError:
                    self.send_json(500, {"error": "index.html missing"})
                    return
                self.send_response(200)
                self.send_header("content-type", "text/html; charset=utf-8")
                self.send_header("content-length", str(len(body)))
                self.send_header("x-content-type-options", "nosniff")
                self.end_headers()
                self.wfile.write(body)
                return

            if path == "/api/healthz":
                self.send_json(200, {"status": "ok"})
                return

            if path == "/api/events":
                if not self.authorized(allow_query=True):
                    self.send_json(401, {"error": "unauthorized"})
                    return
                self.serve_events()
                return

            if not path.startswith("/api/"):
                self.send_json(404, {"error": "not found"})
                return
            if not self.authorized():
                self.send_json(401, {"error": "unauthorized"})
                return

            m = re.match(r"^/api/sessions/([^/]+)/messages$", path)
            if m and ID_RE.match(m.group(1)):
                sid = urllib.parse.quote(m.group(1), safe="")
                self.proxy("GET", f"/api/session/{sid}/message" + qp(params, ["limit", "order", "cursor", "type"]),
                           do_sanitize=True)
                return
            m = re.match(r"^/api/sessions/([^/]+)/permissions$", path)
            if m and ID_RE.match(m.group(1)):
                sid = urllib.parse.quote(m.group(1), safe="")
                self.proxy("GET", f"/api/session/{sid}/permission")
                return
            if path == "/api/sessions":
                self.proxy("GET", "/api/session" + qp(params, ["limit", "order", "search", "cursor", "parentID", "archived"]))
                return
            if path == "/api/sessions/active":
                self.proxy("GET", "/api/session/active")
                return
            if path == "/api/permissions":
                self.proxy("GET", "/api/permission/request")
                return
            if path == "/api/info":
                self.proxy("GET", "/api/info")
                return
            self.send_json(404, {"error": "not found"})

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            if not path.startswith("/api/") or not self.authorized():
                self.send_json(401, {"error": "unauthorized"})
                return
            try:
                body = self.read_body()
            except (ValueError, json.JSONDecodeError) as e:
                self.send_json(400, {"error": str(e)})
                return

            def bad(msg):
                self.send_json(400, {"error": msg})

            if path == "/api/sessions":
                directory = body.get("directory", "")
                if not isinstance(directory, str) or not directory.startswith("/"):
                    return bad("directory (absolute path) required")
                self.proxy("POST", "/api/session", body={"location": {"directory": directory}})
                return

            m = re.match(r"^/api/sessions/([^/]+)/prompt$", path)
            if m and ID_RE.match(m.group(1)):
                text = body.get("text", "")
                if not isinstance(text, str) or not text.strip():
                    return bad("text required")
                payload = {"text": text}
                if body.get("delivery") in ("steer", "queue"):
                    payload["delivery"] = body["delivery"]
                sid = urllib.parse.quote(m.group(1), safe="")
                self.proxy("POST", f"/api/session/{sid}/prompt", body=payload, timeout=60)
                return

            m = re.match(r"^/api/sessions/([^/]+)/interrupt$", path)
            if m and ID_RE.match(m.group(1)):
                sid = urllib.parse.quote(m.group(1), safe="")
                self.proxy("POST", f"/api/session/{sid}/interrupt", body={})
                return

            m = re.match(r"^/api/sessions/([^/]+)/permissions/([^/]+)/reply$", path)
            if m and ID_RE.match(m.group(1)) and ID_RE.match(m.group(2)):
                if body.get("decision") not in ("once", "always", "reject"):
                    return bad("decision must be once|always|reject")
                payload = {"decision": body["decision"]}
                if isinstance(body.get("message"), str):
                    payload["message"] = body["message"]
                sid = urllib.parse.quote(m.group(1), safe="")
                rid = urllib.parse.quote(m.group(2), safe="")
                self.proxy("POST", f"/api/session/{sid}/permission/{rid}/reply", body=payload)
                return
            self.send_json(404, {"error": "not found"})

        def serve_events(self):
            q = app.hub.subscribe()
            try:
                self.send_response(200)
                self.send_header("content-type", "text/event-stream")
                self.send_header("cache-control", "no-cache")
                self.send_header("x-content-type-options", "nosniff")
                self.end_headers()
                self.wfile.write(b'data: {"type":"webui.connected","data":{}}\n\n')
                self.wfile.flush()
                while True:
                    try:
                        payload = q.get(timeout=15)
                        self.wfile.write(f"data: {payload}\n\n".encode())
                    except queue.Empty:
                        self.wfile.write(b": heartbeat\n\n")
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                pass
            finally:
                app.hub.unsubscribe(q)

    return Handler


def find_opencode(explicit):
    if explicit:
        return explicit
    found = shutil.which("opencode")
    if found:
        return found
    for cand in (Path.home() / ".opencode" / "bin" / "opencode",
                 Path("/etc/profiles/per-user/lucy/bin/opencode")):
        if cand.is_file():
            return str(cand)
    return "opencode"


def main():
    ap = argparse.ArgumentParser(description="OpenCode session webui (homelab remote prompting)")
    ap.add_argument("--listen", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=4097)
    ap.add_argument("--token-file", default=None)
    ap.add_argument("--opencode-bin", default=None)
    args = ap.parse_args()

    token = load_or_create_token(args.token_file)
    upstream = Upstream(find_opencode(args.opencode_bin))
    app = App(upstream, token)

    threading.Thread(target=upstream.stream_events, args=(app.hub.publish,), daemon=True,
                     name="upstream-events").start()

    server = ThreadingHTTPServer((args.listen, args.port), make_handler(app))
    server.daemon_threads = True
    log(f"listening on http://{args.listen}:{args.port} (token auth required)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    sys.exit(main())
