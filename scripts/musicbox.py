#!/usr/bin/env python3
"""Small, LAN-only web controller for an mpv instance."""

import argparse
import base64
import hashlib
import ipaddress
import json
import math
import os
import random
import re
import select
import socket
import struct
import subprocess
import tempfile
import threading
import time
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from html import unescape as html_unescape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ALLOWED_HOSTS = {
    "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
    "youtu.be", "www.youtu.be", "soundcloud.com", "www.soundcloud.com",
    "m.soundcloud.com", "on.soundcloud.com",
}
# Plain-HTTP audio hosted on this LAN by IP literal (e.g.
# http://10.8.0.108:8000/Fotze.mp3 served from a workstation). Scoped to
# the mireo LAN only — no loopback/link-local/other RFC1918, so a guest
# cannot make the player fetch arbitrary internal endpoints. IP literals
# only (no DNS-rebinding to internal names) and audio suffixes only.
# Note: mpv/yt-dlp may still follow redirects from an allowed URL; the
# check is on the initial URL.
LAN_HTTP_NETWORKS = tuple(
    ipaddress.ip_network(network)
    for network in ("10.8.0.0/24", "fd00:cafe:1::/64")
)
LAN_AUDIO_SUFFIXES = (".mp3", ".m4a", ".ogg", ".opus", ".flac", ".wav")
MAX_BODY = 8192
SEARCH_SOURCES = {"youtube": "ytsearch10", "soundcloud": "scsearch10", "bandcamp": "bcsearch10"}
IMAGE_HOSTS = ("ytimg.com", "sndcdn.com", "bcbits.com")
STATIC_ASSETS = {
    "/manifest.webmanifest": (
        "application/manifest+json; charset=utf-8",
        '''{
  "id": "/",
  "name": "Musicbox",
  "short_name": "Musicbox",
  "description": "Musikplayer für dein Zuhause",
  "lang": "de",
  "start_url": "/",
  "scope": "/",
  "display": "standalone",
  "orientation": "portrait",
  "background_color": "#101311",
  "theme_color": "#101311",
  "icons": [
    {"src": "/musicbox-icon.svg", "sizes": "any", "type": "image/svg+xml", "purpose": "any"},
    {"src": "/musicbox-maskable.svg", "sizes": "any", "type": "image/svg+xml", "purpose": "maskable"}
  ]
}'''.encode("utf-8"),
    ),
    "/musicbox-icon.svg": (
        "image/svg+xml",
        b'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <rect width="512" height="512" rx="112" fill="#a9dec0"/>
  <g fill="none" stroke="#15241b" stroke-linecap="round" stroke-width="30">
    <path d="M140 205v102M198 145v222M256 100v312M314 155v202M372 210v92"/>
  </g>
</svg>''',
    ),
    "/musicbox-maskable.svg": (
        "image/svg+xml",
        b'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <rect width="512" height="512" fill="#15241b"/>
  <circle cx="256" cy="256" r="220" fill="#a9dec0"/>
  <g fill="none" stroke="#15241b" stroke-linecap="round" stroke-width="27">
    <path d="M168 216v80M212 170v172M256 136v240M300 176v160M344 220v72"/>
  </g>
</svg>''',
    ),
}
# The guest firewall only permits mireo to reach this service. Identity is
# injected by its Caddy LDAP gateway (ldap-guard), never accepted from arbitrary peers.
TRUSTED_PROXIES = {"127.0.0.1", "::1", "10.8.0.1", "fd00:cafe:1::1"}

# Soundcraft-Ui-style main-channel EQ: HPF + 4 parametric peak bands
# (LF/MF1/MF2/HF, all peaking like the Ui channel EQ). The Polk T15
# correction is the default state; the same state is duplicated in
# hosts/mireo/musicbox-service.nix (the player's initial --af) and reaches
# this process as JSON via --eq-defaults (EQ_DEFAULTS below is only the
# fallback for tests/manual runs). The lavfi bridge is labelled @meter:
# without a label af-metadata/* stays empty. The bridge ends with a
# 32-input amerge: the audible stereo pair plus 31 one-octave band taps,
# each analysed by the single astats (Passthrough channels 3..33 in
# af-metadata/meter feed the Live UI's RTA); pan trims back to stereo.
# Bypass ("enabled": false) only drops the four PEQ bands — the HPF and
# RTA taps stay live, mirroring the Ui's PEQ-in/out semantics.
EQ_GAIN_MIN, EQ_GAIN_MAX = -20.0, 20.0
EQ_Q_MIN, EQ_Q_MAX = 0.1, 10.0
EQ_HPF_MIN, EQ_HPF_MAX = 20.0, 1000.0
EQ_BAND_META = (
    ("LF", 20.0, 20000.0),
    ("MF1", 20.0, 20000.0),
    ("MF2", 20.0, 20000.0),
    ("HF", 20.0, 20000.0),
)
EQ_DEFAULTS = {
    "enabled": True,
    "hpf": {"enabled": False, "freq": 20.0},
    "bands": [
        {"freq": 70.0, "gain": 3.0, "q": 1.2},
        {"freq": 250.0, "gain": -1.5, "q": 1.2},
        {"freq": 3000.0, "gain": 1.5, "q": 1.2},
        {"freq": 10000.0, "gain": 0.0, "q": 1.2},
    ],
}
# 31 ISO 1/3-octave RTA centres, 20 Hz..20 kHz (log-spaced endpoints).
RTA_FREQS = tuple(round(20 * 1000 ** (i / 30)) for i in range(31))
EQ_METER_FILTER = "astats=metadata=1:reset=1:measure_perchannel=Peak_level+RMS_level:measure_overall=none"


def _eq_number(value, lo, hi, step=None):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError("Ungültige EQ-Werte")
    if not lo <= value <= hi or (step is not None and abs(value / step - round(value / step)) > 1e-9):
        raise ValueError("Ungültige EQ-Werte")
    return float(value) + 0.0  # also normalises -0.0 to 0.0


def valid_eq_state(value):
    if not isinstance(value, dict) or set(value) != {"enabled", "hpf", "bands"}:
        raise ValueError("Ungültige EQ-Werte")
    if type(value["enabled"]) is not bool:
        raise ValueError("Ungültige EQ-Werte")
    hpf = value["hpf"]
    if not isinstance(hpf, dict) or set(hpf) != {"enabled", "freq"} or type(hpf["enabled"]) is not bool:
        raise ValueError("Ungültige EQ-Werte")
    bands = value["bands"]
    if not isinstance(bands, list) or len(bands) != len(EQ_BAND_META):
        raise ValueError("Ungültige EQ-Werte")
    checked_bands = []
    for band, (_, lo, hi) in zip(bands, EQ_BAND_META):
        if not isinstance(band, dict) or set(band) != {"freq", "gain", "q"}:
            raise ValueError("Ungültige EQ-Werte")
        freq = _eq_number(band["freq"], lo, hi)
        checked_bands.append({
            "freq": min(hi, round(freq, 2)),
            "gain": _eq_number(band["gain"], EQ_GAIN_MIN, EQ_GAIN_MAX, 0.5),
            "q": _eq_number(band["q"], EQ_Q_MIN, EQ_Q_MAX, 0.05),
        })
    return {
        "enabled": value["enabled"],
        "hpf": {"enabled": hpf["enabled"], "freq": _eq_number(hpf["freq"], EQ_HPF_MIN, EQ_HPF_MAX)},
        "bands": checked_bands,
    }


def _rta_graph():
    taps = "".join(f"[t{i}]" for i in range(len(RTA_FREQS)))
    outs = "".join(f"[t{i}o]" for i in range(len(RTA_FREQS)))
    branches = "".join(
        f"[t{i}]aformat=channel_layouts=mono,bandpass=f={freq}:width_type=o:w=1[t{i}o];"
        for i, freq in enumerate(RTA_FREQS)
    )
    return (
        f"asplit={len(RTA_FREQS) + 1}[main]{taps};"
        "[main]aformat=channel_layouts=stereo[mainout];"
        + branches
        + f"[mainout]{outs}amerge=inputs={len(RTA_FREQS) + 1},"
        + EQ_METER_FILTER
        + ",pan=stereo|c0=c0|c1=c1"
    )


def eq_lavfi(state, auto_gain=0.0):
    parts = []
    if state["hpf"]["enabled"]:
        parts.append(f"highpass=f={state['hpf']['freq']:g}")
    if state["enabled"]:
        for band in state["bands"]:
            parts.append(f"equalizer=f={band['freq']:g}:t=q:w={band['q']:g}:g={band['gain']:g}")
    if auto_gain:
        parts.append(f"volume={auto_gain:g}dB")
    parts.append(_rta_graph())
    return "@meter:lavfi=[" + ",".join(parts) + "]"


def autogain_boost(mean_rms_db):
    """Boost (dB) for a quiet track: gentle, boost-only, capped.

    Target RMS is -18 dBFS (typical mastered music); tracks within 1 dB of
    it stay untouched, quieter tracks get up to +9 dB in 0.5 dB steps.
    """
    if mean_rms_db >= -19.0:
        return 0.0
    return round(min(9.0, -18.0 - mean_rms_db) * 2) / 2


def parse_eq_state(spec):
    try:
        return valid_eq_state(json.loads(spec))
    except ValueError:
        raise ValueError("Ungültige EQ-Standardwerte") from None


def _volume_compensation(volume):
    if isinstance(volume, bool) or not isinstance(volume, (int, float)) or not math.isfinite(volume):
        return 0.0
    if volume > 0:
        return 20 * math.log10(volume / 100)
    return -60.0


def _dbfs(raw, key, compensation):
    try:
        value = float(raw.get(key))
    except (TypeError, ValueError):
        return None
    if math.isnan(value):
        return None
    if value == float("-inf"):
        return -60.0
    return round(max(-60.0, min(6.0, value + compensation)), 1)


def meter_from(raw, volume, paused, idle):
    """Post-volume dBFS peaks/RMS from astats metadata, or None when unusable.

    astats sits before mpv's volume stage, so the current volume is applied
    here. Paused players keep serving a stale snapshot, hence the gate.
    Channels 1-2 of the merged RTA frame are the audible stereo pair.
    """
    if paused or idle or not isinstance(raw, dict):
        return None
    compensation = _volume_compensation(volume)

    def db(key):
        return _dbfs(raw, key, compensation)

    peak_l, rms_l = db("lavfi.astats.1.Peak_level"), db("lavfi.astats.1.RMS_level")
    peak_r, rms_r = db("lavfi.astats.2.Peak_level"), db("lavfi.astats.2.RMS_level")
    if peak_l is None and peak_r is None:
        return None
    return {
        "peak_l": peak_l,
        "peak_r": peak_l if peak_r is None else peak_r,  # mono source: no channel 2
        "rms_l": rms_l,
        "rms_r": rms_l if rms_r is None else rms_r,
    }


def rta_from(raw, volume, paused, idle):
    """Per-band RMS dBFS for the RTA taps (astats channels 3..33), or None."""
    if paused or idle or not isinstance(raw, dict):
        return None
    keys = [f"lavfi.astats.{i + 3}.RMS_level" for i in range(len(RTA_FREQS))]
    if not any(key in raw for key in keys):
        return None
    compensation = _volume_compensation(volume)
    values = []
    for key in keys:
        value = _dbfs(raw, key, compensation)
        values.append(-60.0 if value is None else value)
    return values


def clip_from(meter):
    if not meter:
        return False
    peaks = [peak for peak in (meter["peak_l"], meter["peak_r"]) if peak is not None]
    return bool(peaks) and max(peaks) >= -1.0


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


def _source_matches(source, hostname):
    if not hostname:
        return False
    if source == "youtube":
        return hostname in {
            "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
            "youtu.be", "www.youtu.be",
        }
    if source == "soundcloud":
        return hostname == "soundcloud.com" or hostname.endswith(".soundcloud.com")
    if source == "bandcamp":
        return hostname == "bandcamp.com" or hostname.endswith(".bandcamp.com")
    return False


def bandcamp_headers(cookie_file):
    """Headers for bandcamp.com fetches, with an optional user-exported cookie.

    The file (written by the user on the VM, never committed) holds the
    Cookie header value on line 1 and an optional matching User-Agent on
    line 2, exported from a browser that passed bandcamp's JS challenge.
    Anything unreadable or malformed falls back to no cookie, so a stale
    export can never break the link-based flow.
    """
    headers = {"User-Agent": "musicbox/1.0"}
    if not cookie_file:
        return headers
    try:
        with open(cookie_file, "rb") as stream:
            raw = stream.read(16385)
    except OSError:
        return headers
    if len(raw) > 16384:
        return headers
    lines = [line.strip() for line in raw.decode("utf-8", "replace").splitlines() if line.strip()]
    if not 1 <= len(lines) <= 2:
        return headers
    cookie = lines[0]
    if len(cookie) > 8192 or "=" not in cookie or any(not 32 <= ord(c) < 127 for c in cookie):
        return headers
    headers["Cookie"] = cookie
    if len(lines) == 2 and len(lines[1]) <= 512 and all(32 <= ord(c) < 127 for c in lines[1]):
        headers["User-Agent"] = lines[1]
    return headers


class Search:
    """Bounded, cached provider searches using the existing yt-dlp extractor."""

    def __init__(self, cookie_file=None):
        self.lock = threading.Lock()
        self.slots = threading.BoundedSemaphore(2)
        self.cache = OrderedDict()
        self.opener = build_opener(NoRedirect())
        self.cookie_file = cookie_file

    _source_matches = staticmethod(_source_matches)

    def search(self, source, query, limit=10):
        if isinstance(limit, bool) or not isinstance(limit, int) or not 1 <= limit <= 25:
            raise ValueError("Ungültige Trefferzahl")
        if not isinstance(source, str) or source not in SEARCH_SOURCES:
            raise ValueError("Bitte YouTube oder SoundCloud auswählen")
        if not isinstance(query, str) or not 1 <= len(query) <= 200 or any(ord(c) < 32 for c in query):
            raise ValueError("Bitte einen Suchbegriff mit höchstens 200 Zeichen eingeben")
        query = " ".join(query.split())
        if not query:
            raise ValueError("Bitte einen Suchbegriff eingeben")
        key = (source, query, limit)
        with self.lock:
            cached = self.cache.get(key)
            if cached and cached[0] > time.monotonic():
                self.cache.move_to_end(key)
                return cached[1]
        if not self.slots.acquire(blocking=False):
            raise RuntimeError("Die Suche ist ausgelastet. Bitte gleich erneut versuchen.")
        try:
            if source == "bandcamp":
                search_url = "https://bandcamp.com/search?" + urlencode({"q": query, "item_type": "t"})
                request = Request(search_url, headers=bandcamp_headers(self.cookie_file))
                with self.opener.open(request, timeout=10) as response:
                    data = response.read(2 * 1024 * 1024 + 1)
                if len(data) > 2 * 1024 * 1024:
                    raise ValueError("Search response too large")
                items = self.bandcamp_results(data.decode("utf-8", "replace"), limit)
            else:
                # Flat extraction avoids resolving/downloading every stream. Keep
                # subprocess output off the web process's heap and cap JSON reads.
                with tempfile.TemporaryFile() as output:
                    subprocess.run(
                        [
                            "yt-dlp", "--ignore-config", "--no-cache-dir", "--flat-playlist",
                            "--dump-single-json", "--skip-download", "--no-warnings",
                            "--socket-timeout", "8", "--retries", "1", "--extractor-retries", "1",
                            "--", SEARCH_SOURCES[source].rstrip("0123456789") + str(limit) + ":" + query,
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
                items = self.results(source, entries, limit)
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
    def bandcamp_results(html_text, limit=10):
        if "<title>Client Challenge</title>" in html_text or "searchresult" not in html_text:
            raise ValueError("Invalid Bandcamp search response")
        items = []
        seen = set()
        for chunk in html_text.split("searchresult"):
            if len(items) >= limit:
                break
            href = re.search(r'href="(https://[a-z0-9.-]+\.bandcamp\.com/(?:track|album)/[^"?#\s]+)"', chunk)
            if not href:
                continue
            url = track_url(href.group(1))
            if not url or url in seen:
                continue
            heading = re.search(r'class="heading">(.*?)</div>', chunk)
            if not heading:
                continue
            title = " ".join(html_unescape(re.sub(r"<[^>]+>", "", heading.group(1))).split())[:300]
            if not title:
                continue
            author = ""
            subhead = re.search(r'class="subhead">(.*?)</div>', chunk)
            if subhead:
                text = " ".join(html_unescape(re.sub(r"<[^>]+>", "", subhead.group(1))).split())
                if text.startswith("by "):
                    text = text[3:]
                author = text[:200]
            thumb = re.search(r'<img[^>]+src="(https://[^"]*bcbits\.com[^"]*)"', chunk)
            thumbnail = thumb.group(1) if thumb and valid_thumbnail(thumb.group(1)) else None
            items.append({
                "url": url,
                "title": title,
                "author": author,
                "thumbnail": thumbnail,
                "duration": None,
            })
            seen.add(url)
        return items

    @staticmethod
    def results(source, entries, limit=10):
        items = []
        seen = set()
        for entry in entries[:limit]:
            if not isinstance(entry, dict):
                continue
            url = next((entry.get(key) for key in ("webpage_url", "original_url", "url") if valid_url(entry.get(key))), None)
            if not url or url in seen or not _source_matches(source, urlsplit(url).hostname):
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
        if parts.hostname and (parts.hostname == "bandcamp.com" or parts.hostname.endswith(".bandcamp.com")):
            segments = [segment for segment in parts.path.split("/") if segment]
            if segments:
                label = unquote(segments[-1]).replace("-", " ")
                subdomain = parts.hostname[: -len(".bandcamp.com")] if parts.hostname.endswith(".bandcamp.com") else ""
                if subdomain == "www":
                    subdomain = ""
                if label.strip():
                    return f"Bandcamp · {subdomain} – {label}" if subdomain else f"Bandcamp · {label}"
            return "Bandcamp · Titel"
        if parts.hostname and (parts.hostname == "soundcloud.com" or parts.hostname.endswith(".soundcloud.com")):
            path = unquote(parts.path.strip("/"))
            return "SoundCloud · " + (path.replace("/", " – ").replace("-", " ") or "Titel")
        if _is_lan_audio_url(parts):
            name = _lan_url_title(parts)
            return f"LAN · {name}" if name else "LAN-Titel"
    except (ValueError, AttributeError):
        pass
    return "Unbekannter Titel"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class TitleResolver:
    """Fetch public titles in the background, without account tokens."""

    def __init__(self, cookie_file=None):
        self.lock = threading.Lock()
        self.cache = OrderedDict()
        self.pending = set()
        self.executor = ThreadPoolExecutor(max_workers=2, thread_name_prefix="musicbox-title")
        self.opener = build_opener(NoRedirect())
        self.cookie_file = cookie_file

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
            parts = urlsplit(url)
            host = parts.hostname
            if _is_lan_audio_url(parts):
                # Never send private LAN URLs to public oEmbed endpoints.
                title = _lan_url_title(parts)
            elif host and (host == "bandcamp.com" or host.endswith(".bandcamp.com")):
                # Bandcamp has no usable oEmbed here; the title is in og:title.
                request = Request(url, headers=bandcamp_headers(self.cookie_file))
                with self.opener.open(request, timeout=4) as response:
                    data = response.read(1024 * 1024 + 1)
                if len(data) <= 1024 * 1024:
                    og_title = re.search(r'property="og:title" content="([^"]*)"', data.decode("utf-8", "replace"))
                    if og_title:
                        value = " ".join(html_unescape(og_title.group(1)).split())
                        value = re.sub(r",\s*by(?:\s+.*)?$", "", value)
                        title = value[:300] or None
            else:
                endpoint = "https://soundcloud.com/oembed" if host == "soundcloud.com" or host.endswith(".soundcloud.com") else "https://www.youtube.com/oembed"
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

def _is_lan_audio_url(url):
    if url.scheme != "http" or url.username is not None or url.password is not None:
        return False
    if not url.path or url.path == "/" or not url.path.lower().endswith(LAN_AUDIO_SUFFIXES):
        return False
    try:
        port = url.port
        address = ipaddress.ip_address(url.hostname or "")
    except ValueError:
        return False
    if port is not None and not 1 <= port <= 65535:
        return False
    return any(address.version == network.version and address in network
               for network in LAN_HTTP_NETWORKS)


def _lan_url_title(parts):
    name = unquote(parts.path.rsplit("/", 1)[-1])
    lowered = name.lower()
    for suffix in LAN_AUDIO_SUFFIXES:
        if lowered.endswith(suffix):
            name = name[: -len(suffix)]
            break
    return " ".join(name.replace("-", " ").replace("_", " ").split())[:300] or None


def valid_url(value):
    if not isinstance(value, str) or not value or len(value) > 4096:
        return False
    if any(c.isspace() or ord(c) < 32 for c in value):
        return False
    try:
        url = urlsplit(value)
        is_bandcamp = bool(url.hostname) and (url.hostname == "bandcamp.com" or url.hostname.endswith(".bandcamp.com"))
        if is_bandcamp:
            segments = [segment for segment in url.path.split("/") if segment]
            if len(segments) != 2 or segments[0] not in {"track", "album"} or not segments[1]:
                return False
        if url.hostname in {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}:
            if url.path not in {"/watch", "/playlist"} and not url.path.startswith(("/shorts/", "/live/", "/embed/")):
                return False
        return (
            (
                url.scheme == "https"
                and (url.hostname in ALLOWED_HOSTS or is_bandcamp)
                and url.port in (None, 443)
                and url.username is None
                and url.password is None
                and bool(url.path and url.path != "/")
            )
            or _is_lan_audio_url(url)
        )
    except ValueError:
        return False


def track_url(value):
    """Canonical single-track URL, ignoring playlist and tracking parameters."""
    if not valid_url(value):
        return None
    parts = urlsplit(value)
    if parts.hostname and (parts.hostname == "bandcamp.com" or parts.hostname.endswith(".bandcamp.com")):
        segments = [segment for segment in parts.path.split("/") if segment]
        if len(segments) == 2 and segments[0] in {"track", "album"} and segments[1]:
            return f"https://{parts.hostname}/{segments[0]}/{segments[1]}"
        return None
    path = parts.path.strip("/").split("/")
    if parts.hostname in {"youtu.be", "www.youtu.be"}:
        video = path[0] if len(path) == 1 else ""
    elif parts.hostname == "soundcloud.com" or parts.hostname.endswith(".soundcloud.com"):
        if parts.hostname != "on.soundcloud.com" and len(path) == 2 and all(path):
            return "https://soundcloud.com/" + "/".join(path)
        return None
    elif parts.path == "/watch":
        video = parse_qs(parts.query).get("v", [""])[0]
    else:
        video = path[1] if len(path) == 2 and path[0] in {"shorts", "live", "embed"} else ""
    if re.fullmatch(r"[A-Za-z0-9_-]+", video):
        return "https://www.youtube.com/watch?v=" + video
    return None


def mpv_messages(stream):
    while line := stream.readline(65537):
        if len(line) > 65536:
            raise OSError("mpv response too large")
        yield json.loads(line)


def mpv_command(socket_path, command):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(3)
        conn.connect(socket_path)
        conn.sendall(json.dumps({"command": command}).encode() + b"\n")
        with conn.makefile("rb") as stream:
            for response in mpv_messages(stream):
                if "error" in response:
                    if response["error"] != "success":
                        raise ValueError(response["error"])
                    return response.get("data")
    raise OSError("mpv disconnected")


def queue_seconds(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        return None
    return float(value)


def _original_order(items, order):
    """Original queue order restricted to items (as a multiset).

    Entries from order that no longer remain drop out; items missing from
    order keep their playback order at the end. This keeps the saved
    shuffle_order a permutation of items even as tracks advance, are
    removed, or are appended while shuffle mode is on.
    """
    available = {}
    for url in items:
        available[url] = available.get(url, 0) + 1
    result = []
    for url in order or []:
        if available.get(url, 0) > 0:
            result.append(url)
            available[url] -= 1
    for url in items:
        if available.get(url, 0) > 0:
            result.append(url)
            available[url] -= 1
    return result


def reorder_upcoming(socket_path, playlist, current, desired_ids):
    """Move the entries after current into desired_ids order.

    Only backwards playlist-move commands are issued (each wanted entry is
    moved into its slot), so entries up to and including current keep their
    places: the played/current prefix the queue UI relies on is untouched.
    desired_ids must be a permutation of the ids after current.
    """
    if current < 0:
        return
    positions = [item["id"] for item in playlist]
    for offset, wanted in enumerate(desired_ids):
        slot = current + 1 + offset
        at = positions.index(wanted)
        if at != slot:
            mpv_command(socket_path, ["playlist-move", at, slot])
            positions.insert(slot, positions.pop(at))


QUEUE_SAVE_INTERVAL = 10  # seconds between position/pause snapshots while playing
QUEUE_RESTORE_TIMEOUT = 120  # seconds to wait for the restored track to load before seeking
QUEUE_MAX_ITEMS = 10000
QUEUE_MAX_BYTES = 8 * 1024 * 1024


class QueueStore:
    """Persist the unfinished queue so a reboot or player restart resumes it.

    snapshot() must be called with the player lock held (consistent playlist
    and properties) and never raises: persistence must not break playback
    control. Saved items run from the current entry onward, so already-played
    entries never resurrect. A pristine player (empty playlist, nothing
    current) never overwrites the file: that is exactly the boot/restart
    window in which restore() still has to read it. While a restore seeks its
    first track, snapshots stay suppressed and the pre-restore file remains
    intact, so a crash in that window simply restores again next boot.
    """

    def __init__(self, path, socket_path):
        self.path = Path(path)
        self.socket_path = socket_path
        self.restoring = False
        self.thread = None

    def player(self, *command):
        return mpv_command(self.socket_path, list(command))

    def _write(self, data):
        tmp = None
        try:
            parent = self.path.parent
            parent.mkdir(parents=True, exist_ok=True)
            fd, tmp = tempfile.mkstemp(dir=str(parent), prefix=".queue-", suffix=".tmp")
            with os.fdopen(fd, "w", encoding="utf-8") as stream:
                json.dump(data, stream)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(tmp, self.path)
            tmp = None  # the rename consumed it; nothing left to clean up
            try:
                dir_fd = os.open(str(parent), os.O_RDONLY)
                try:
                    os.fsync(dir_fd)
                finally:
                    os.close(dir_fd)
            except OSError:
                pass
        except OSError:
            if tmp is not None:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass

    def snapshot(self, autoplay_enabled, shuffle_state=None):
        # shuffle_state ({"enabled": bool, "order": [urls]}) is shared with the
        # web handler; snapshot prunes its order in place to the remaining
        # queue so the saved file and the in-memory mode stay in sync. Callers
        # hold the player lock, as documented above.
        shuffle_enabled = bool(shuffle_state and shuffle_state.get("enabled"))
        if self.restoring:
            return
        try:
            playlist = self.player("get_property", "playlist") or []
            current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
            if current < 0:
                if playlist:
                    # Played entries are retained after EOF/stop: queue finished.
                    self._write({"version": 1, "items": [], "position": None,
                                 "paused": False, "autoplay": bool(autoplay_enabled),
                                 "shuffle": shuffle_enabled, "shuffle_order": []})
                    if shuffle_state is not None:
                        shuffle_state["order"] = []
                return
            items = []
            position = None
            for offset, item in enumerate(playlist[current:]):
                if not valid_url(url := item.get("filename")):
                    continue
                items.append(url)
                if offset == 0:  # the position belongs to the current track only
                    try:
                        position = queue_seconds(self.player("get_property", "time-pos"))
                    except ValueError:
                        position = None
            try:
                paused = self.player("get_property", "pause") is True
            except ValueError:
                paused = False
            if shuffle_enabled:
                order = _original_order(items, shuffle_state.get("order"))
            else:
                order = list(items)
            if shuffle_state is not None:
                shuffle_state["order"] = order
            self._write({"version": 1, "items": items, "position": position,
                         "paused": paused, "autoplay": bool(autoplay_enabled),
                         "shuffle": shuffle_enabled, "shuffle_order": order})
        except (OSError, ValueError, AttributeError, TypeError):
            pass

    def clear(self, autoplay_enabled, shuffle_state=None):
        if shuffle_state is not None:
            shuffle_state["order"] = []
        self._write({"version": 1, "items": [], "position": None,
                     "paused": False, "autoplay": bool(autoplay_enabled),
                     "shuffle": bool(shuffle_state and shuffle_state.get("enabled")),
                     "shuffle_order": []})

    def load(self):
        try:
            with self.path.open("rb") as stream:
                raw = stream.read(QUEUE_MAX_BYTES + 1)
            if len(raw) > QUEUE_MAX_BYTES:
                return None
            data = json.loads(raw)
        except (OSError, ValueError):
            return None
        if not isinstance(data, dict):
            return None
        items = data.get("items")
        if not isinstance(items, list) or len(items) > QUEUE_MAX_ITEMS or not all(valid_url(url) for url in items):
            return None
        position = data.get("position")
        if position is not None:
            position = queue_seconds(position)
            if position is None:
                return None
        paused, autoplay = data.get("paused", False), data.get("autoplay", False)
        shuffle, shuffle_order = data.get("shuffle", False), data.get("shuffle_order", items)
        if not isinstance(paused, bool) or not isinstance(autoplay, bool) or not isinstance(shuffle, bool):
            return None
        if (not isinstance(shuffle_order, list) or len(shuffle_order) > QUEUE_MAX_ITEMS
                or not all(valid_url(url) for url in shuffle_order)):
            return None
        return {"items": items, "position": position, "paused": paused, "autoplay": autoplay,
                "shuffle": shuffle,
                "shuffle_order": _original_order(items, shuffle_order) if shuffle else list(items)}

    def restore(self, autoplay, lock, shuffle_state=None):
        """Reload a saved unfinished queue into a pristine player.

        Returns the seek/pause thread (None when nothing was restored). The
        load phase runs under the player lock; seeking and pausing happen in
        the thread so a slow stream (yt-dlp) never blocks playback controls.
        """
        if self.restoring:
            return None
        saved = self.load()
        if saved is None or not saved["items"]:
            return None
        with lock:
            try:
                playlist = self.player("get_property", "playlist") or []
                idle = self.player("get_property", "idle-active")
            except (OSError, ValueError):
                return None
            if playlist or idle is not True:
                return None  # player already has a queue; never clobber it
            self.restoring = True
            try:
                self.player("loadfile", saved["items"][0], "replace")
                for url in saved["items"][1:]:
                    self.player("loadfile", url, "append")
            except (OSError, ValueError):
                self.restoring = False
                return None
            autoplay.enabled = saved["autoplay"]
            if shuffle_state is not None:
                shuffle_state["enabled"] = saved["shuffle"]
                shuffle_state["order"] = list(saved["shuffle_order"])
        self.thread = threading.Thread(
            target=self._finish_restore, args=(saved, autoplay, lock, shuffle_state),
            name="musicbox-queue-restore", daemon=True,
        )
        self.thread.start()
        return self.thread

    def _finish_restore(self, saved, autoplay, lock, shuffle_state=None):
        try:
            expected = saved["items"][0]
            position = saved["position"]
            seeked = position is None or position == 0
            paused_applied = not saved["paused"]
            matched = False
            deadline = time.monotonic() + QUEUE_RESTORE_TIMEOUT
            while time.monotonic() < deadline:
                try:
                    playlist = self.player("get_property", "playlist") or []
                    current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                    if current < 0:
                        if matched:
                            break  # playback stopped or moved on during restore
                    elif playlist[current].get("filename") == expected:
                        matched = True
                        if not paused_applied:
                            self.player("set_property", "pause", True)
                            paused_applied = True
                        if not seeked:
                            try:
                                duration = self.player("get_property", "duration")
                            except ValueError:
                                duration = None  # stream still resolving; keep polling
                            if isinstance(duration, (int, float)) and math.isfinite(duration):
                                self.player("set_property", "time-pos", position)
                                seeked = True
                        if paused_applied and seeked:
                            break
                    elif matched:
                        break  # the user already skipped to another track
                except (OSError, ValueError):
                    break
                time.sleep(0.25)
        finally:
            self.restoring = False
            with lock:
                self.snapshot(autoplay.enabled, shuffle_state)


class Autoplay:
    """Continue after a natural EOF, independently of connected web clients."""

    def __init__(self, socket_path, player_lock, search, queue_store=None):
        self.socket_path = socket_path
        self.lock = player_lock
        self.search = search
        self.queue_store = queue_store
        self.on_connect = None
        self.on_track_start = None
        self.enabled = False
        self.shuffle_state = None  # shared dict owned by make_handler, if any
        self.track = None
        self.finished = None

    def _snapshot(self):
        # Callers hold the player lock; snapshot() reads a consistent playlist.
        if self.queue_store is not None:
            self.queue_store.snapshot(self.enabled, self.shuffle_state)

    def player(self, *command):
        return mpv_command(self.socket_path, list(command))

    def monitor(self):
        while True:
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
                    conn.connect(self.socket_path)
                    conn.sendall(b'{"command":["observe_property",1,"idle-active"]}\n')
                    if self.on_connect is not None:
                        # Fresh player (boot or restart): reload the saved queue
                        # before events start snapshotting over it.
                        try:
                            self.on_connect()
                        except (OSError, ValueError):
                            pass
                    with conn.makefile("rb") as stream:
                        for event in mpv_messages(stream):
                            self.handle_event(event)
            except (OSError, ValueError):
                pass  # Reconnect if mpv isn't ready or has restarted.
            with self.lock:
                self.track = self.finished = None
            time.sleep(1)

    def handle_event(self, event):
        kind = event.get("event")
        if kind == "property-change" and event.get("name") == "idle-active" and event.get("data") is True:
            with self.lock:
                finished = self.finished
                self._snapshot()  # exhausted queue: retained playlist, no current
            if finished is not None:
                self.continue_after(finished)
            return

        with self.lock:
            if kind == "start-file":
                self.track = self.finished = None
                self._snapshot()  # natural track change: persist from the new current on
                if self.on_track_start is not None:
                    self.on_track_start(event.get("playlist_entry_id"))
            elif kind == "file-loaded":
                playlist = self.player("get_property", "playlist") or []
                entry = next((item for item in playlist if item.get("current")), None)
                if entry and valid_url(url := entry.get("filename")):
                    try:
                        title = self.player("get_property", "media-title")
                    except ValueError:
                        title = None
                    self.track = (entry["id"], url, title or entry.get("title") or fallback_title(url))
            elif kind == "end-file":
                if self.enabled and event.get("reason") == "eof" and self.track and self.track[0] == event.get("playlist_entry_id"):
                    self.finished = self.track
                self.track = None

    def exhausted_playlist(self, entry_id):
        if self.player("get_property", "idle-active") is not True or self.player("get_property", "pause"):
            return None
        # mpv keeps played entries after EOF. The finished title must be the
        # last entry and there must be no entry starting in the meantime.
        playlist = self.player("get_property", "playlist")
        if playlist and playlist[-1]["id"] == entry_id and not any(item.get("current") for item in playlist):
            return playlist
        return None

    def continue_after(self, finished):
        entry_id, url, title = finished
        try:
            with self.lock:
                if self.finished is not finished or not self.exhausted_playlist(entry_id):
                    return
            if _is_lan_audio_url(urlsplit(url)):
                return  # No meaningful public search to continue a LAN file with.
            hostname = urlsplit(url).hostname or ""
            source = "bandcamp" if _source_matches("bandcamp", hostname) else "soundcloud" if _source_matches("soundcloud", hostname) else "youtube"
            # Prefer the artist when the player title has the usual Artist - Track form.
            query = " ".join("".join(c if ord(c) >= 32 else " " for c in title).split())
            results = self.search.search(source, (query.split(" - ", 1)[0] or query)[:200])
            with self.lock:
                if self.finished is not finished or not (playlist := self.exhausted_playlist(entry_id)):
                    return  # A user stopped playback, disabled Autoplay or queued another song.
                played = {track_url(item.get("filename")) for item in playlist}
                for item in results:
                    candidate = track_url(item["url"])
                    if candidate and candidate not in played and item["title"].casefold() != title.casefold():
                        self.player("loadfile", candidate, "append-play")
                        self._snapshot()
                        break
        except (RuntimeError, ValueError):
            pass  # A failed search or no playable results leaves mpv idle.
        finally:
            with self.lock:
                if self.finished is finished:
                    self.finished = None


def make_handler(socket_path, html, live_html=None, *, monitor_player=False, eq_defaults=None, state_path=None, bandcamp_cookie_file=None):
    player_lock = threading.Lock()
    titles = TitleResolver(bandcamp_cookie_file)
    search = Search(bandcamp_cookie_file)
    queue_store = QueueStore(state_path, socket_path) if state_path else None
    # Shuffle mode: enabled flag plus the queue's original (pre-shuffle) URL
    # order, kept in sync by QueueStore.snapshot pruning. Off means the
    # playback order itself is the original order.
    shuffle_state = {"enabled": False, "order": []}
    autoplay = Autoplay(socket_path, player_lock, search, queue_store=queue_store)
    autoplay.shuffle_state = shuffle_state
    if queue_store is not None:
        autoplay.on_connect = lambda: queue_store.restore(autoplay, player_lock, shuffle_state)
    # Runtime EQ lives only in the player; a player restart reloads the Nix
    # defaults, so the restart action resets this back to initial_eq below.
    initial_eq = valid_eq_state(eq_defaults) if eq_defaults is not None else valid_eq_state(EQ_DEFAULTS)
    eq_state = {"state": initial_eq}
    # Auto-gain: after ~5 s of a track, boost quiet titles gently (once per
    # track, reset on track change). Measured on the pre-volume astats RMS
    # with any previously applied boost removed by the track reset.
    autogain_state = {"enabled": True, "db": 0.0, "track_id": None, "power": 0.0, "samples": 0, "applied": False}

    def autogain_reset(track_id):
        autogain_state.update(track_id=track_id, power=0.0, samples=0, applied=False)
        if autogain_state["db"] != 0.0:
            autogain_state["db"] = 0.0
            mpv_command(socket_path, ["set_property", "af", eq_lavfi(eq_state["state"], 0.0)])

    def autogain_loop():
        while True:
            time.sleep(0.5)
            try:
                if not autogain_state["enabled"] or autogain_state["applied"]:
                    continue
                track = autoplay.track
                if not track or track[0] != autogain_state["track_id"]:
                    continue
                if mpv_command(socket_path, ["get_property", "pause"]) or mpv_command(socket_path, ["get_property", "idle-active"]):
                    continue
                raw = mpv_command(socket_path, ["get_property", "af-metadata/meter"])
                if not isinstance(raw, dict):
                    continue
                powers = []
                for ch in (1, 2):
                    level = _dbfs(raw, f"lavfi.astats.{ch}.RMS_level", 0.0)
                    if level is not None and level > -55:
                        powers.append(10 ** (level / 10))
                if not powers:
                    continue
                autogain_state["power"] += sum(powers) / len(powers)
                autogain_state["samples"] += 1
                if autogain_state["samples"] < 10:
                    continue
                mean_db = 10 * math.log10(autogain_state["power"] / autogain_state["samples"])
                boost = autogain_boost(mean_db)
                if boost < 1.0:
                    continue
                with player_lock:
                    if autogain_state["track_id"] != track[0] or autogain_state["applied"] or not autogain_state["enabled"]:
                        continue
                    autogain_state["db"] = boost
                    autogain_state["applied"] = True
                    mpv_command(socket_path, ["set_property", "af", eq_lavfi(eq_state["state"], boost)])
            except (OSError, ValueError):
                pass

    autoplay.on_track_start = autogain_reset
    if monitor_player:
        threading.Thread(target=autoplay.monitor, name="musicbox-autoplay", daemon=True).start()
        threading.Thread(target=autogain_loop, name="musicbox-autogain", daemon=True).start()
        if queue_store is not None:
            def save_queue_periodically():
                # Position/pause drift between events and control actions, so a
                # crash or power loss resumes near where playback actually was.
                while True:
                    time.sleep(QUEUE_SAVE_INTERVAL)
                    with player_lock:
                        queue_store.snapshot(autoplay.enabled, shuffle_state)

            threading.Thread(target=save_queue_periodically, name="musicbox-queue-saver", daemon=True).start()

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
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
            self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src https://*.ytimg.com https://*.sndcdn.com https://*.bcbits.com; base-uri 'none'; frame-ancestors 'none'")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(body)

        def _websocket_meter(self):
            # Realtime push: observe mpv properties on one persistent IPC
            # connection and forward each change immediately (no polling).
            # Falls back to a 40 Hz read loop if the IPC connect fails.
            key = self.headers.get("Sec-WebSocket-Key")
            if not key:
                return self.respond(400, {"error": "Ungültige Anfrage"})
            accept = base64.b64encode(
                hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
            ).decode()
            self.send_response(101, "Switching Protocols")
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()
            self.close_connection = True

            def prop(name):
                try:
                    return mpv_command(socket_path, ["get_property", name])
                except ValueError:
                    return None

            def send_frame(body):
                if len(body) < 126:
                    header = bytes([0x81, len(body)])
                elif len(body) < 65536:
                    header = bytes([0x81, 126]) + struct.pack(">H", len(body))
                else:
                    header = bytes([0x81, 127]) + struct.pack(">Q", len(body))
                self.wfile.write(header + body)
                self.wfile.flush()

            conn = None
            try:
                conn = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                conn.settimeout(0.25)
                conn.connect(socket_path)
                for prop_id, name in ((1, "af-metadata/meter"), (2, "pause"), (3, "volume"),
                                      (4, "time-pos"), (5, "duration"), (6, "idle-active")):
                    conn.sendall(json.dumps({"command": ["observe_property", prop_id, name]}).encode() + b"\n")
            except OSError:
                if conn is not None:
                    conn.close()
                conn = None
            try:
                if conn is None:
                    last_body, since_send = None, 0
                    while True:
                        try:
                            readable, _, _ = select.select([self.connection], [], [], 0)
                            if readable and not self.connection.recv(1, socket.MSG_PEEK):
                                break  # client went away
                        except (OSError, ValueError):
                            break
                        with player_lock:
                            paused, idle, volume = prop("pause"), prop("idle-active"), prop("volume")
                            raw_meter = prop("af-metadata/meter")
                            meter = meter_from(raw_meter, volume, paused, idle)
                            payload = {
                                "meter": meter,
                                "clip": clip_from(meter),
                                "rta": rta_from(raw_meter, volume, paused, idle),
                                "autogain": {"enabled": autogain_state["enabled"], "db": autogain_state["db"]},
                                "volume": volume,
                                "paused": paused,
                                "idle": idle,
                                "position": prop("time-pos"),
                                "duration": prop("duration"),
                                "eq": eq_state["state"],
                            }
                        body = json.dumps(payload).encode()
                        since_send += 1
                        if body != last_body or since_send >= 40:  # dedupe, 1 s heartbeat
                            send_frame(body)
                            last_body, since_send = body, 0
                        time.sleep(0.025)
                else:
                    cache = {
                        "raw": prop("af-metadata/meter"),
                        "paused": prop("pause"),
                        "idle": prop("idle-active"),
                        "volume": prop("volume"),
                        "position": prop("time-pos"),
                        "duration": prop("duration"),
                    }
                    last_body, last_sent_at = None, 0.0

                    def send_payload(force=False):
                        nonlocal last_body, last_sent_at
                        meter = meter_from(cache["raw"], cache["volume"], cache["paused"], cache["idle"])
                        payload = {
                            "meter": meter,
                            "clip": clip_from(meter),
                            "rta": rta_from(cache["raw"], cache["volume"], cache["paused"], cache["idle"]),
                            "autogain": {"enabled": autogain_state["enabled"], "db": autogain_state["db"]},
                            "volume": cache["volume"],
                            "paused": cache["paused"],
                            "idle": cache["idle"],
                            "position": cache["position"],
                            "duration": cache["duration"],
                            "eq": eq_state["state"],
                        }
                        body = json.dumps(payload).encode()
                        if not force and body == last_body and time.time() - last_sent_at < 1.0:
                            return
                        send_frame(body)
                        last_body, last_sent_at = body, time.time()

                    send_payload(force=True)
                    buf = b""
                    while True:
                        try:
                            chunk = conn.recv(65536)
                        except socket.timeout:
                            send_payload()  # heartbeat / catch-up if events paused
                            continue
                        if not chunk:
                            break  # player went away; client reconnects
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            if not line.strip():
                                continue
                            try:
                                msg = json.loads(line)
                            except ValueError:
                                continue
                            if msg.get("event") != "property-change":
                                continue
                            name = msg.get("name")
                            if name == "af-metadata/meter":
                                cache["raw"] = msg.get("data")
                            elif name == "pause":
                                cache["paused"] = msg.get("data")
                            elif name == "idle-active":
                                cache["idle"] = msg.get("data")
                            elif name == "volume":
                                cache["volume"] = msg.get("data")
                            elif name == "time-pos":
                                cache["position"] = msg.get("data")
                            elif name == "duration":
                                cache["duration"] = msg.get("data")
                            else:
                                continue
                            send_payload()
            except (OSError, ValueError):
                pass  # client disconnected
            finally:
                if conn is not None:
                    conn.close()

        def do_GET(self):
            if self.path == "/":
                return self.respond(200, html, "text/html; charset=utf-8")
            if self.path == "/live":
                if live_html is None:
                    return self.respond(404, {"error": "Nicht gefunden"})
                return self.respond(200, live_html, "text/html; charset=utf-8")
            if self.path in STATIC_ASSETS:
                content_type, body = STATIC_ASSETS[self.path]
                return self.respond(200, body, content_type)
            if urlsplit(self.path).path == "/api/search":
                try:
                    params = parse_qs(urlsplit(self.path).query, max_num_fields=4)
                    try:
                        limit = int(params.get("limit", ["10"])[0])
                    except (TypeError, ValueError):
                        raise ValueError("Ungültige Trefferzahl") from None
                    items = search.search(params.get("source", [""])[0], params.get("q", [""])[0], limit)
                    return self.respond(200, {"items": items})
                except ValueError as error:
                    return self.respond(400, {"error": str(error)})
                except RuntimeError as error:
                    return self.respond(503, {"error": str(error)})
            if urlsplit(self.path).path == "/api/ws":
                return self._websocket_meter()
            if self.path == "/api/meter":
                # Lightweight level-meter poll (the Live UI polls this at
                # 4 Hz; the full status above stays at 1 Hz).
                try:
                    def prop(name):
                        try:
                            return mpv_command(socket_path, ["get_property", name])
                        except ValueError:
                            return None

                    with player_lock:
                        paused, idle, volume = prop("pause"), prop("idle-active"), prop("volume")
                        raw_meter = prop("af-metadata/meter")
                        meter = meter_from(raw_meter, volume, paused, idle)
                        rta = rta_from(raw_meter, volume, paused, idle)
                    return self.respond(200, {"meter": meter, "clip": clip_from(meter), "rta": rta,
                                             "autogain": {"enabled": autogain_state["enabled"], "db": autogain_state["db"]}})
                except (OSError, json.JSONDecodeError):
                    return self.respond(503, {"error": "Player nicht erreichbar"})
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
                    paused, idle, volume = prop("pause"), prop("idle-active"), prop("volume")
                    raw_meter = prop("af-metadata/meter")
                    meter_value = meter_from(raw_meter, volume, paused, idle)
                    state = {
                        "user": self.user(),
                        "permissions": {"queue": True, "control": self.user() is not None},
                        "title": prop("media-title"),
                        "paused": paused,
                        "idle": idle,
                        "volume": volume,
                        "position": prop("time-pos"),
                        "duration": prop("duration"),
                        "seekable": prop("seekable"),
                        "queue": len(playlist),
                        "can_previous": current > 0,
                        "autoplay": autoplay.enabled,
                        "shuffle": shuffle_state["enabled"],
                        "autoplay_searching": autoplay.finished is not None,
                        "eq": eq_state["state"],
                        "meter": meter_value,
                        "clip": clip_from(meter_value),
                        "rta": rta_from(raw_meter, volume, paused, idle),
                        "autogain": {"enabled": autogain_state["enabled"], "db": autogain_state["db"]},
                    }
                exhausted = current < 0 and state["idle"] is True
                state["items"] = [
                    {
                        "id": item["id"],
                        "title": (state["title"] if item.get("current") and state["title"] else None)
                        or item.get("title") or (titles.title(item.get("filename")) if not exhausted and index >= current else None)
                        or fallback_title(item.get("filename")),
                        "current": bool(item.get("current")),
                        "played": exhausted or index < current,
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
                        raise ValueError("Nur HTTPS-Links von YouTube, SoundCloud oder Bandcamp sowie LAN-Audiodateien (http://private-IP/...mp3)")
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
                elif action == "autoplay":
                    if type(request.get("value")) is not bool:
                        raise ValueError("Ungültiger Autoplay-Wert")
                    command = None
                elif action == "shuffle":
                    if type(request.get("value")) is not bool:
                        raise ValueError("Ungültiger Shuffle-Wert")
                    command = None
                elif action == "autogain":
                    if type(request.get("value")) is not bool:
                        raise ValueError("Ungültiger Auto-Gain-Wert")
                    command = None
                elif action == "restart":
                    command = None
                elif action == "volume":
                    value = request.get("value")
                    if isinstance(value, bool) or not isinstance(value, int) or not 0 <= value <= 100:
                        raise ValueError("Ungültige Lautstärke")
                    command = ["set_property", "volume", value]
                elif action == "eq":
                    # Strict validation is the only guard: mpv accepts a broken
                    # lavfi graph with "success" and then plays unfiltered.
                    # The af command is built under player_lock below so the
                    # autogain boost is current, not a pre-lock snapshot.
                    new_eq = valid_eq_state(request.get("value"))
                    command = None
                elif action in ("play-item", "remove-item", "move-up", "move-down", "seek"):
                    command = None  # Validated against live player state under the lock below.
                else:
                    raise ValueError("Unbekannte Aktion")
                if action == "restart":
                    if queue_store is not None:
                        with player_lock:
                            queue_store.snapshot(autoplay.enabled, shuffle_state)
                    try:
                        subprocess.run(
                            ["systemctl", "restart", "musicbox-player.service"],
                            check=True, timeout=20, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                        )
                    except (OSError, subprocess.SubprocessError):
                        return self.respond(503, {"error": "Player konnte nicht neu gestartet werden"})
                    with player_lock:
                        autoplay.track = autoplay.finished = None
                    eq_state["state"] = valid_eq_state(initial_eq)  # player reloads the Nix --af defaults
                    autogain_state.update(db=0.0, track_id=None, power=0.0, samples=0, applied=False)
                    if queue_store is not None:
                        # The monitor's reconnect hook retries this if the fresh
                        # player's socket is not up yet.
                        queue_store.restore(autoplay, player_lock, shuffle_state)
                    return self.respond(200, {"ok": True})
                with player_lock:
                    if action == "autoplay":
                        autoplay.enabled = request["value"]
                        if not autoplay.enabled:
                            autoplay.finished = None
                    if action == "autogain":
                        autogain_state["enabled"] = request["value"]
                        if not autogain_state["enabled"]:
                            # Clear applied too, otherwise re-enabling can
                            # never boost the current track again.
                            autogain_state.update(db=0.0, applied=False, power=0.0, samples=0)
                            mpv_command(socket_path, ["set_property", "af", eq_lavfi(eq_state["state"], 0.0)])
                    was_idle = action == "queue" and mpv_command(socket_path, ["get_property", "idle-active"])
                    if action == "shuffle":
                        playlist = mpv_command(socket_path, ["get_property", "playlist"]) or []
                        current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                        upcoming = playlist[current + 1:] if current >= 0 else []
                        if request["value"] and not shuffle_state["enabled"]:
                            # Remember the pre-shuffle order (current onward, as
                            # snapshot saves it) so disabling can restore it.
                            shuffle_state["order"] = [
                                item.get("filename") for item in playlist[current:]
                                if valid_url(item.get("filename"))
                            ] if current >= 0 else []
                            desired = [item["id"] for item in upcoming]
                            random.shuffle(desired)
                            reorder_upcoming(socket_path, playlist, current, desired)
                            shuffle_state["enabled"] = True
                        elif not request["value"] and shuffle_state["enabled"]:
                            by_url = {}
                            for item in upcoming:
                                by_url.setdefault(item.get("filename"), []).append(item["id"])
                            desired = []
                            for url in shuffle_state["order"]:
                                ids = by_url.get(url)
                                if ids:
                                    desired.append(ids.pop(0))
                            chosen = set(desired)
                            desired += [item["id"] for item in upcoming if item["id"] not in chosen]
                            reorder_upcoming(socket_path, playlist, current, desired)
                            shuffle_state["enabled"] = False
                            shuffle_state["order"] = []
                    elif action == "clear-queue":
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
                    if action == "eq":
                        command = ["set_property", "af", eq_lavfi(new_eq, autogain_state["db"])]
                    if command is not None:
                        mpv_command(socket_path, command)
                    if action == "eq":
                        eq_state["state"] = new_eq
                    if action == "queue" and shuffle_state["enabled"]:
                        # New tracks join at a random upcoming slot instead of
                        # the end; snapshot() records them last in the
                        # original order, so disabling puts them there.
                        playlist = mpv_command(socket_path, ["get_property", "playlist"]) or []
                        current = next((i for i, item in enumerate(playlist) if item.get("current")), -1)
                        if current >= 0 and len(playlist) - 1 > current:
                            slot = random.randint(current + 1, len(playlist) - 1)
                            if slot != len(playlist) - 1:
                                mpv_command(socket_path, ["playlist-move", len(playlist) - 1, slot])
                    if action in ("play", "queue", "stop", "next", "previous", "play-item"):
                        autoplay.finished = None
                    if action == "stop":
                        autoplay.track = None
                    # mpv retains pause when playback is started explicitly.
                    if action in ("play", "play-item", "previous") or was_idle:
                        mpv_command(socket_path, ["set_property", "pause", False])
                    if queue_store is not None:
                        if action == "stop":
                            queue_store.clear(autoplay.enabled, shuffle_state)  # explicit stop ends the session
                        elif action not in ("eq", "volume"):
                            # EQ/volume don't mutate the queue; their snapshot
                            # would fsync under the player lock on every send.
                            queue_store.snapshot(autoplay.enabled, shuffle_state)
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
    parser.add_argument("--live-html", required=True)
    parser.add_argument("--eq-defaults")
    parser.add_argument("--state-file")
    parser.add_argument("--bandcamp-cookie-file")
    args = parser.parse_args()
    try:
        eq_defaults = parse_eq_state(args.eq_defaults) if args.eq_defaults else None
    except ValueError as error:
        parser.error(str(error))
    handler = make_handler(
        args.socket, Path(args.html).read_bytes(),
        live_html=Path(args.live_html).read_bytes(),
        monitor_player=True, eq_defaults=eq_defaults, state_path=args.state_file,
        bandcamp_cookie_file=args.bandcamp_cookie_file,
    )
    ThreadingHTTPServer((args.listen, args.port), handler).serve_forever()


if __name__ == "__main__":
    main()
