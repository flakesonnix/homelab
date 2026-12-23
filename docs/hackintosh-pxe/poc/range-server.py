#!/usr/bin/env python3
"""Minimal HTTP Range server (PoC): HEAD + GET with single-range support.
Standard library only. Logs every request to stderr for PoC evidence."""
import re, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(sys.argv[1]); PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 18080

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, fmt, *args):
        print(f"{self.command} {self.path} {fmt % args}", file=sys.stderr, flush=True)
    def _file(self):
        name = self.path.lstrip("/").split("?")[0]
        f = (ROOT / name).resolve()
        return f if ROOT.resolve() in f.parents and f.is_file() else None
    def do_HEAD(self):
        f = self._file()
        if not f: return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Length", str(f.stat().st_size))
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
    def do_GET(self):
        f = self._file()
        if not f: return self.send_error(404)
        size = f.stat().st_size
        rng = self.headers.get("Range", "")
        m = re.match(r"bytes=(\d+)-(\d*)$", rng)
        start, end = (int(m.group(1)), int(m.group(2)) if m.group(2) else size - 1) if m else (0, size - 1)
        end = min(end, size - 1)
        self.send_response(206 if m else 200)
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        if m: self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        with open(f, "rb") as fh:
            fh.seek(start); remain = end - start + 1
            while remain > 0:
                chunk = fh.read(min(1 << 20, remain))
                if not chunk: break
                self.wfile.write(chunk); remain -= len(chunk)

ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
