#!/usr/bin/env python3
"""Small, LAN-only web controller for an mpv instance."""

import argparse
import json
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

ALLOWED_HOSTS = {
    "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
    "youtu.be", "www.youtu.be", "soundcloud.com", "www.soundcloud.com",
    "m.soundcloud.com", "on.soundcloud.com",
}
MAX_BODY = 8192


def valid_url(value):
    if not isinstance(value, str) or not value or len(value) > 4096:
        return False
    if any(c.isspace() or ord(c) < 32 for c in value):
        return False
    try:
        url = urlsplit(value)
        if url.hostname in {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}:
            if url.path not in {"/watch", "/playlist"} and not url.path.startswith(("/shorts/", "/live/", "/embed/")):
                return False
        return (
            url.scheme == "https"
            and url.hostname in ALLOWED_HOSTS
            and url.port in (None, 443)
            and url.username is None
            and url.password is None
            and bool(url.path and url.path != "/")
        )
    except ValueError:
        return False


def mpv_command(socket_path, command):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(3)
        conn.connect(socket_path)
        conn.sendall(json.dumps({"command": command}).encode() + b"\n")
        with conn.makefile("rb") as stream:
            while line := stream.readline(65537):
                if len(line) > 65536:
                    raise OSError("mpv response too large")
                response = json.loads(line)
                if "error" in response:
                    if response["error"] != "success":
                        raise ValueError(response["error"])
                    return response.get("data")
    raise OSError("mpv disconnected")


def make_handler(socket_path, html):
    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup()
            self.connection.settimeout(10)

        def respond(self, code, body, content_type="application/json; charset=utf-8"):
            if not isinstance(body, bytes):
                body = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path == "/":
                return self.respond(200, html, "text/html; charset=utf-8")
            if self.path != "/api/status":
                return self.respond(404, {"error": "Nicht gefunden"})
            try:
                def prop(name):
                    try:
                        return mpv_command(socket_path, ["get_property", name])
                    except ValueError:
                        return None

                return self.respond(200, {
                    "title": prop("media-title"),
                    "paused": prop("pause"),
                    "idle": prop("idle-active"),
                    "volume": prop("volume"),
                    "queue": prop("playlist-count"),
                })
            except (OSError, json.JSONDecodeError):
                return self.respond(503, {"error": "Player nicht erreichbar"})

        def do_POST(self):
            if self.path != "/api/control":
                return self.respond(404, {"error": "Nicht gefunden"})
            # A browser must preflight cross-origin requests with this header.
            if self.headers.get("X-Musicbox") != "1" or self.headers.get_content_type() != "application/json":
                return self.respond(403, {"error": "Anfrage abgelehnt"})
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= MAX_BODY:
                    raise ValueError("Ungültige Anfragegröße")
                request = json.loads(self.rfile.read(size))
                if not isinstance(request, dict):
                    raise ValueError("Ungültige Anfrage")
                action = request.get("action")
                if action in ("play", "queue"):
                    url = request.get("url")
                    if not valid_url(url):
                        raise ValueError("Nur öffentliche HTTPS-Links von YouTube oder SoundCloud")
                    command = ["loadfile", url, "replace" if action == "play" else "append-play"]
                elif action == "pause":
                    command = ["cycle", "pause"]
                elif action == "stop":
                    command = ["stop"]
                elif action == "next":
                    command = ["playlist-next", "force"]
                elif action == "volume":
                    value = request.get("value")
                    if isinstance(value, bool) or not isinstance(value, int) or not 0 <= value <= 100:
                        raise ValueError("Ungültige Lautstärke")
                    command = ["set_property", "volume", value]
                else:
                    raise ValueError("Unbekannte Aktion")
                mpv_command(socket_path, command)
                # mpv retains pause when loadfile replaces the current track.
                if action == "play":
                    mpv_command(socket_path, ["set_property", "pause", False])
                return self.respond(200, {"ok": True})
            except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as error:
                return self.respond(400, {"error": str(error)})
            except OSError:
                return self.respond(503, {"error": "Player nicht erreichbar"})

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--listen", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8095)
    parser.add_argument("--socket", required=True)
    parser.add_argument("--html", required=True)
    args = parser.parse_args()
    ThreadingHTTPServer((args.listen, args.port), make_handler(args.socket, Path(args.html).read_bytes())).serve_forever()


if __name__ == "__main__":
    main()
