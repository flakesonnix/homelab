#!/usr/bin/env python3
"""Small, LAN-only web controller for an mpv instance."""

import argparse
import json
import math
import socket
import subprocess
import tempfile
import threading
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ALLOWED_HOSTS = {
    "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
    "youtu.be", "www.youtu.be", "soundcloud.com", "www.soundcloud.com",
    "m.soundcloud.com", "on.soundcloud.com",
}
MAX_BODY = 8192
SEARCH_SOURCES = {"youtube": "ytsearch10", "soundcloud": "scsearch10"}
IMAGE_HOSTS = ("ytimg.com", "sndcdn.com")
# The guest firewall only permits mireo to reach this service. Identity is
# injected by its Caddy/LDAP gateway, never accepted from arbitrary peers.
TRUSTED_PROXIES = {"127.0.0.1", "::1", "10.8.0.1", "fd00:cafe:1::1"}


def valid_thumbnail(value):
    if not isinstance(value, str) or len(value) > 4096:
        return False
    try:
        url = urlsplit(value)
        return (
            url.scheme == "https"
            and url.username is None and url.password is None
            and url.port in (None, 443)
            and bool(url.hostname)
            and any(url.hostname == host or url.hostname.endswith("." + host) for host in IMAGE_HOSTS)
            and not any(c.isspace() or ord(c) < 32 for c in value)
        )
    except ValueError:
        return False


class Search:
    """Bounded, cached provider searches using the existing yt-dlp extractor."""

    def __init__(self):
        self.lock = threading.Lock()
        self.slots = threading.BoundedSemaphore(2)
        self.cache = OrderedDict()

    def search(self, source, query):
        if not isinstance(source, str) or source not in SEARCH_SOURCES:
            raise ValueError("Bitte YouTube oder SoundCloud auswählen")
        if not isinstance(query, str) or not 1 <= len(query) <= 200 or any(ord(c) < 32 for c in query):
            raise ValueError("Bitte einen Suchbegriff mit höchstens 200 Zeichen eingeben")
        query = " ".join(query.split())
        if not query:
            raise ValueError("Bitte einen Suchbegriff eingeben")
        key = (source, query)
        with self.lock:
            cached = self.cache.get(key)
            if cached and cached[0] > time.monotonic():
                self.cache.move_to_end(key)
                return cached[1]
        if not self.slots.acquire(blocking=False):
            raise RuntimeError("Die Suche ist ausgelastet. Bitte gleich erneut versuchen.")
        try:
            # Flat extraction avoids resolving/downloading every stream. Keep
            # subprocess output off the web process's heap and cap JSON reads.
            with tempfile.TemporaryFile() as output:
                subprocess.run(
                    [
                        "yt-dlp", "--ignore-config", "--no-cache-dir", "--flat-playlist",
                        "--dump-single-json", "--skip-download", "--no-warnings",
                        "--socket-timeout", "8", "--retries", "1", "--extractor-retries", "1",
                        "--", SEARCH_SOURCES[source] + ":" + query,
                    ],
                    stdout=output, stderr=subprocess.DEVNULL, timeout=25, check=True,
                )
                output.seek(0)
                data = output.read(2 * 1024 * 1024 + 1)
            if len(data) > 2 * 1024 * 1024:
                raise ValueError("Search response too large")
            entries = json.loads(data).get("entries")
            if not isinstance(entries, list):
                raise ValueError("Invalid search response")
            items = self.results(source, entries)
        except (OSError, ValueError, AttributeError, subprocess.SubprocessError) as error:
            raise RuntimeError("Suche momentan nicht verfügbar. Bitte später erneut versuchen oder einen Link einfügen.") from error
        finally:
            self.slots.release()
        with self.lock:
            self.cache[key] = (time.monotonic() + 300, items)
            self.cache.move_to_end(key)
            while len(self.cache) > 50:
                self.cache.popitem(last=False)
        return items

    @staticmethod
    def results(source, entries):
        items = []
        seen = set()
        for entry in entries[:10]:
            if not isinstance(entry, dict):
                continue
            url = next((entry.get(key) for key in ("webpage_url", "original_url", "url") if valid_url(entry.get(key))), None)
            if not url or url in seen or ("soundcloud.com" in urlsplit(url).hostname) != (source == "soundcloud"):
                continue
            title = entry.get("title")
            if not isinstance(title, str) or not title.strip():
                continue
            thumbnails = entry.get("thumbnails")
            candidates = [entry.get("thumbnail")]
            if isinstance(thumbnails, list):
                candidates.extend(thumb.get("url") for thumb in reversed(thumbnails) if isinstance(thumb, dict))
            thumbnail = next((value for value in candidates if valid_thumbnail(value)), None)
            author = entry.get("uploader") or entry.get("channel")
            duration = entry.get("duration")
            items.append({
                "url": url,
                "title": " ".join(title.split())[:300],
                "author": " ".join(author.split())[:200] if isinstance(author, str) else "",
                "thumbnail": thumbnail,
                "duration": duration if type(duration) in (int, float) and math.isfinite(duration) and duration >= 0 else None,
            })
            seen.add(url)
        return items


def fallback_title(url):
    """Use a readable, query-free label until metadata is available."""
    try:
        parts = urlsplit(url)
        if parts.hostname in {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}:
            video = parse_qs(parts.query).get("v", [""])[0] or parts.path.rsplit("/", 1)[-1]
            return f"YouTube · {video}" if video else "YouTube-Titel"
        if parts.hostname in {"youtu.be", "www.youtu.be"}:
            return f"YouTube · {parts.path.strip('/')}"
        if parts.hostname and parts.hostname.endswith("soundcloud.com"):
            path = unquote(parts.path.strip("/"))
            return "SoundCloud · " + (path.replace("/", " – ").replace("-", " ") or "Titel")
    except (ValueError, AttributeError):
        pass
    return "Unbekannter Titel"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class TitleResolver:
    """Fetch public oEmbed titles in the background, without account tokens."""

    def __init__(self):
        self.lock = threading.Lock()
        self.cache = OrderedDict()
        self.pending = set()
        self.executor = ThreadPoolExecutor(max_workers=2, thread_name_prefix="musicbox-title")
        self.opener = build_opener(NoRedirect())

    def title(self, url):
        if not valid_url(url):
            return None
        now = time.monotonic()
        with self.lock:
            cached = self.cache.get(url)
            if cached and cached[0] > now:
                self.cache.move_to_end(url)
                return cached[1]
            if url not in self.pending and len(self.pending) < 32:
                self.pending.add(url)
                self.executor.submit(self.resolve, url)
        return None

    def resolve(self, url):
        title = None
        try:
            host = urlsplit(url).hostname
            endpoint = "https://soundcloud.com/oembed" if host.endswith("soundcloud.com") else "https://www.youtube.com/oembed"
            request = Request(endpoint + "?" + urlencode({"url": url, "format": "json"}), headers={"User-Agent": "musicbox/1.0"})
            with self.opener.open(request, timeout=4) as response:
                data = response.read(65537)
            if len(data) <= 65536:
                value = json.loads(data).get("title")
                if isinstance(value, str):
                    title = " ".join(value.split())[:300] or None
        except (OSError, ValueError, UnicodeError, AttributeError):
            pass
        finally:
            with self.lock:
                self.pending.discard(url)
                self.cache[url] = (time.monotonic() + (3600 if title else 120), title)
                self.cache.move_to_end(url)
                while len(self.cache) > 200:
                    self.cache.popitem(last=False)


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
    player_lock = threading.Lock()
    titles = TitleResolver()
    search = Search()

    class Handler(BaseHTTPRequestHandler):
        def user(self):
            user = self.headers.get("Remote-User")
            if self.client_address[0] not in TRUSTED_PROXIES or not user or len(user) > 200 or any(ord(c) < 32 for c in user):
                return None
            return user.strip() or None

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
            self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src https://*.ytimg.com https://*.sndcdn.com; base-uri 'none'; frame-ancestors 'none'")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path == "/":
                return self.respond(200, html, "text/html; charset=utf-8")
            if urlsplit(self.path).path == "/api/search":
                try:
                    params = parse_qs(urlsplit(self.path).query, max_num_fields=4)
                    items = search.search(params.get("source", [""])[0], params.get("q", [""])[0])
                    return self.respond(200, {"items": items})
                except ValueError as error:
                    return self.respond(400, {"error": str(error)})
                except RuntimeError as error:
                    return self.respond(503, {"error": str(error)})
            if self.path != "/api/status":
                return self.respond(404, {"error": "Nicht gefunden"})
            try:
                def prop(name):
                    try:
                        return mpv_command(socket_path, ["get_property", name])
                    except ValueError:
                        return None

                with player_lock:
                    playlist = prop("playlist") or []
                    current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                    state = {
                        "user": self.user(),
                        "permissions": {"queue": True, "control": self.user() is not None},
                        "title": prop("media-title"),
                        "paused": prop("pause"),
                        "idle": prop("idle-active"),
                        "volume": prop("volume"),
                        "position": prop("time-pos"),
                        "duration": prop("duration"),
                        "seekable": prop("seekable"),
                        "queue": len(playlist),
                        "can_previous": current > 0,
                    }
                state["items"] = [
                    {
                        "id": item["id"],
                        "title": (state["title"] if item.get("current") and state["title"] else None)
                        or item.get("title") or (titles.title(item.get("filename")) if current < 0 or index >= current else None)
                        or fallback_title(item.get("filename")),
                        "current": bool(item.get("current")),
                        "played": current >= 0 and index < current,
                    }
                    for index, item in enumerate(playlist) if type(item.get("id")) is int
                ]
                return self.respond(200, state)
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
                if action != "queue" and self.user() is None:
                    return self.respond(403, {"error": "Bitte mit LDAP anmelden, um den Player zu steuern. Gäste können nur Titel zur Warteschlange hinzufügen."})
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
                elif action == "previous":
                    command = ["playlist-prev", "weak"]
                elif action == "clear-queue":
                    command = None
                elif action == "volume":
                    value = request.get("value")
                    if isinstance(value, bool) or not isinstance(value, int) or not 0 <= value <= 100:
                        raise ValueError("Ungültige Lautstärke")
                    command = ["set_property", "volume", value]
                elif action in ("play-item", "remove-item", "move-up", "move-down", "seek"):
                    command = None  # Validated against live player state under the lock below.
                else:
                    raise ValueError("Unbekannte Aktion")
                with player_lock:
                    was_idle = action == "queue" and mpv_command(socket_path, ["get_property", "idle-active"])
                    if action == "clear-queue":
                        playlist = mpv_command(socket_path, ["get_property", "playlist"])
                        current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                        current_id = playlist[current]["id"] if current >= 0 else None
                        targets = [item["id"] for item in playlist[current + 1:]]
                        for item_id in reversed(targets):
                            live = mpv_command(socket_path, ["get_property", "playlist"])
                            live_current = next((item["id"] for item in live if item.get("current")), None)
                            if live_current != current_id:
                                raise ValueError("Wiedergabe geändert; bitte erneut versuchen")
                            index = next((i for i, item in enumerate(live) if item.get("id") == item_id), None)
                            if index is not None:
                                mpv_command(socket_path, ["playlist-remove", index])
                    elif action == "seek":
                        value = request.get("value")
                        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                            raise ValueError("Ungültige Position")
                        duration = mpv_command(socket_path, ["get_property", "duration"])
                        seekable = mpv_command(socket_path, ["get_property", "seekable"])
                        if not seekable or not isinstance(duration, (int, float)) or not math.isfinite(duration) or not 0 <= value <= duration:
                            raise ValueError("Position nicht verfügbar")
                        command = ["set_property", "time-pos", value]
                    elif action in ("play-item", "remove-item", "move-up", "move-down"):
                        item_id = request.get("id")
                        if isinstance(item_id, bool) or not isinstance(item_id, int) or item_id < 0:
                            raise ValueError("Ungültiger Titel")
                        playlist = mpv_command(socket_path, ["get_property", "playlist"])
                        index = next((i for i, item in enumerate(playlist) if item.get("id") == item_id), None)
                        if index is None:
                            raise ValueError("Titel nicht mehr in der Warteschlange")
                        current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                        if action == "play-item":
                            command = ["playlist-play-index", index]
                        elif action == "remove-item":
                            if index == current:
                                raise ValueError("Der aktuelle Titel kann nicht entfernt werden")
                            command = ["playlist-remove", index]
                        elif action == "move-up":
                            if index <= max(current + 1, 0):
                                raise ValueError("Titel kann nicht weiter nach oben")
                            command = ["playlist-move", index, index - 1]
                        else:
                            if index <= current or index + 1 >= len(playlist):
                                raise ValueError("Titel kann nicht weiter nach unten")
                            command = ["playlist-move", index + 1, index]
                    if command is not None:
                        mpv_command(socket_path, command)
                    # mpv retains pause when playback is started explicitly.
                    if action in ("play", "play-item", "previous") or was_idle:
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
