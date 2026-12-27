import base64
import hashlib
import importlib.util
import json
import socket
import struct
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import Request, urlopen

spec = importlib.util.spec_from_file_location("musicbox", sys.argv.pop(1))
musicbox = importlib.util.module_from_spec(spec)
spec.loader.exec_module(musicbox)

BANDCAMP_SEARCH_HTML = """
<html><head><title>Search results</title></head><body>
<div class="searchresult">
  <a href="https://artistone.bandcamp.com/track/first-song">First</a>
  <div class="heading">First Song</div>
  <div class="subhead">by Artist One</div>
  <img src="https://f4.bcbits.com/img/a1_5.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://artistone.bandcamp.com/track/first-song?from=search">First dup query</a>
  <div class="heading">First Song Duplicate</div>
  <div class="subhead">by Artist One</div>
  <img src="https://f4.bcbits.com/img/a1_dup.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://artistone.bandcamp.com/track/first-song/">First dup slash</a>
  <div class="heading">First Song Again</div>
  <div class="subhead">by Artist One</div>
  <img src="https://f4.bcbits.com/img/a1_again.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://artisttwo.bandcamp.com/track/no-title-here">No title</a>
  <div class="subhead">by Artist Two</div>
  <img src="https://f4.bcbits.com/img/a2_notitle.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://evilbandcamp.com/track/fake-song">Fake</a>
  <div class="heading">Fake Song</div>
  <div class="subhead">by Evil</div>
  <img src="https://f4.bcbits.com/img/a3_fake.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://artisttwo.bandcamp.com/album/second-album">Second</a>
  <div class="heading">Second Album</div>
  <div class="subhead">by Artist Two</div>
  <img src="https://f4.bcbits.com/img/a2_10.jpg" alt="">
</div>
<div class="searchresult">
  <a href="https://artistthree.bandcamp.com/track/third-song">Third</a>
  <div class="heading">Third Song</div>
  <div class="subhead">by Artist Three</div>
  <img src="https://f4.bcbits.com/img/a3_5.jpg" alt="">
</div>
</body></html>
"""

BANDCAMP_SEARCH_RESULTS = [
    {"url": "https://artistone.bandcamp.com/track/first-song", "title": "First Song",
     "author": "Artist One", "thumbnail": "https://f4.bcbits.com/img/a1_5.jpg", "duration": None},
    {"url": "https://artisttwo.bandcamp.com/album/second-album", "title": "Second Album",
     "author": "Artist Two", "thumbnail": "https://f4.bcbits.com/img/a2_10.jpg", "duration": None},
    {"url": "https://artistthree.bandcamp.com/track/third-song", "title": "Third Song",
     "author": "Artist Three", "thumbnail": "https://f4.bcbits.com/img/a3_5.jpg", "duration": None},
]


class _FakeBytesResponse:
    def __init__(self, payload):
        self.payload = payload

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        pass

    def read(self, size=-1):
        return self.payload if size is None or size < 0 else self.payload[:size]


class _FakeOpener:
    """Records (request, timeout) calls and serves a fixed payload like an opener."""

    def __init__(self, payload):
        self.payload = payload
        self.calls = []

    def open(self, request, timeout=None):
        self.calls.append((request, timeout))
        return _FakeBytesResponse(self.payload)


class FakePlayer:
    """Stateful stand-in for mpv_command, modelling playlist/loadfile/pause."""

    def __init__(self):
        self.playlist = []
        self.pause = False
        self.time_pos = 0
        self.duration = 120
        self.duration_errors = 0  # get_property duration fails this often first (stream resolving)
        self.next_id = 1
        self.commands = []

    def __call__(self, _socket, command):
        self.commands.append(list(command))
        head = command[0]
        if head == "get_property":
            name = command[1]
            if name == "playlist":
                return [dict(item) for item in self.playlist]
            if name == "idle-active":
                return not any(item.get("current") for item in self.playlist)
            if name == "pause":
                return self.pause
            if name == "time-pos":
                return self.time_pos
            if name == "duration":
                if self.duration_errors > 0:
                    self.duration_errors -= 1
                    raise ValueError("not available")
                if any(item.get("current") for item in self.playlist):
                    return self.duration
                raise ValueError("not available")
            raise ValueError(name)
        if head == "loadfile":
            entry = {"id": self.next_id, "filename": command[1]}
            self.next_id += 1
            if command[2] == "replace":
                entry["current"] = True
                self.playlist = [entry]
            else:
                if not any(item.get("current") for item in self.playlist):
                    entry["current"] = True
                self.playlist.append(entry)
            return None
        if head == "set_property":
            if command[1] == "pause":
                self.pause = command[2]
            elif command[1] == "time-pos":
                self.time_pos = command[2]
            return None
        if head == "stop":
            for item in self.playlist:
                item.pop("current", None)
            return None
        raise ValueError(command)


class MusicboxTest(unittest.TestCase):
    def test_allowed_urls(self):
        for url in (
            "https://www.youtube.com/watch?v=abc",
            "https://youtu.be/abc",
            "https://music.youtube.com/playlist?list=abc",
            "https://soundcloud.com/artist/track",
            "https://on.soundcloud.com/abc",
            # Plain-HTTP audio on mireo-LAN IP literals only.
            "http://10.8.0.108:8000/Fotze.mp3",
            "http://[fd00:cafe:1::50]/track.ogg",
        ):
            with self.subTest(url=url):
                self.assertTrue(musicbox.valid_url(url))

    def test_disallowed_urls(self):
        for url in (
            "http://youtube.com/watch?v=abc", "https://youtube.com.evil.test/watch?v=abc",
            "https://youtube.com@127.0.0.1/watch", "https://youtube.com:8080/watch?v=abc",
            "https://youtube.com/redirect?q=http://127.0.0.1/", "file:///etc/passwd",
            "https://soundcloud.com/artist/track\nfoo", "https://soundcloud.com/", None,
            # LAN-HTTP must stay narrow: public IPs, non-audio paths,
            # credentials, hostnames (DNS rebinding) and non-mireo-LAN nets
            # (loopback/link-local too: guests must not reach them) stay out.
            "http://8.8.8.8/song.mp3", "http://10.0.0.5/admin",
            "http://10.0.0.5/song.mp3.exe", "https://10.0.0.5/song.mp3",
            "http://user@10.0.0.5/song.mp3", "http://nas.local/song.mp3",
            "http://192.0.2.1/song.mp3", "http://10.0.0.5/",
            "http://192.168.1.20:8000/song.flac?x=1",
            "http://127.0.0.1:8000/local.opus", "http://169.254.1.1/song.mp3",
            "http://10.8.0.5:99999/song.mp3", "http://10.8.0.5:abc/song.mp3",
        ):
            with self.subTest(url=url):
                self.assertFalse(musicbox.valid_url(url))

    def test_autoplay_canonical_single_tracks(self):
        youtube = "https://www.youtube.com/watch?v=abc"
        for value in ("https://youtu.be/abc?si=xyz", youtube + "&list=PLabc",
                      "https://www.youtube.com/shorts/abc"):
            self.assertEqual(musicbox.track_url(value), youtube)
        soundcloud = "https://soundcloud.com/artist/track"
        self.assertEqual(musicbox.track_url(soundcloud + "?si=xyz"), soundcloud)
        for value in ("https://www.youtube.com/playlist?list=PLabc",
                      "https://soundcloud.com/artist/sets/songs", "https://other.example/track"):
            self.assertIsNone(musicbox.track_url(value))

    def test_autoplay_only_fills_a_finished_queue_and_skips_duplicate_tracks(self):
        first = {"id": 5, "filename": "https://youtu.be/first"}
        last = {"id": 6, "filename": "https://youtu.be/last"}
        for enabled, reason, idle, queued, paused, expected in (
            (True, "eof", True, False, False, True),
            (False, "eof", True, False, False, False),
            (True, "stop", True, False, False, False),
            (True, "error", True, False, False, False),
            (True, "eof", False, False, False, False),
            (True, "eof", True, True, False, False),
            (True, "eof", True, False, True, False),
        ):
            with self.subTest(enabled=enabled, reason=reason, idle=idle, queued=queued, paused=paused):
                search = Mock()
                search.search.return_value = [
                    {"url": "https://www.youtube.com/watch?v=first", "title": "Already played"},
                    {"url": "https://youtu.be/last?si=abc", "title": "Also already played"},
                    {"url": "https://www.youtube.com/playlist?list=mix", "title": "Playlist"},
                    {"url": "https://youtu.be/new", "title": "New song"},
                ]
                autoplay = musicbox.Autoplay("unused", threading.Lock(), search)
                autoplay.enabled = enabled
                props = {"playlist": [first, dict(last, current=True)], "media-title": "Artist - Last song",
                         "idle-active": idle, "pause": paused}
                with patch.object(autoplay, "player", side_effect=lambda *cmd: props.get(cmd[1])) as player:
                    autoplay.handle_event({"event": "file-loaded"})
                    props["playlist"] = [first, last] + ([{"id": 7, "filename": "https://youtu.be/queued"}] if queued else [])
                    autoplay.handle_event({"event": "end-file", "reason": reason, "playlist_entry_id": 6})
                    if idle:
                        autoplay.handle_event({"event": "property-change", "name": "idle-active", "data": True})
                    loads = [cmd.args for cmd in player.call_args_list if cmd.args[0] == "loadfile"]
                    self.assertEqual(loads, [("loadfile", "https://www.youtube.com/watch?v=new", "append-play")] if expected else [])
                    if expected:
                        search.search.assert_called_once_with("youtube", "Artist")
                    else:
                        search.search.assert_not_called()

    def test_autoplay_rechecks_player_after_search(self):
        entry = {"id": 6, "filename": "https://soundcloud.com/artist/last"}
        for change in ("cancelled", "queued", "failed", "none", "continue"):
            with self.subTest(change=change):
                search = Mock()
                autoplay = musicbox.Autoplay("unused", threading.Lock(), search)
                autoplay.enabled = True
                autoplay.finished = (6, entry["filename"], "Artist - Last song")
                props = {"playlist": [entry], "idle-active": True, "pause": False}

                def find(*_args):
                    with autoplay.lock:  # Searches must not block other controls.
                        if change == "cancelled":
                            autoplay.finished = None
                        elif change == "queued":
                            props["playlist"].append({"id": 7, "current": True})
                        elif change == "failed":
                            raise RuntimeError("Search unavailable")
                    return [] if change == "none" else [{"title": "Suggested", "url": "https://soundcloud.com/artist/follow-up?si=xyz"}]

                search.search.side_effect = find
                with patch.object(autoplay, "player", side_effect=lambda *cmd: props.get(cmd[1])) as player:
                    autoplay.continue_after(autoplay.finished)
                    search.search.assert_called_once_with("soundcloud", "Artist")
                    loads = [cmd.args for cmd in player.call_args_list if cmd.args[0] == "loadfile"]
                    self.assertEqual(loads, [("loadfile", "https://soundcloud.com/artist/follow-up", "append-play")] if change == "continue" else [])
                    self.assertIsNone(autoplay.finished)

    def test_queue_snapshot_saves_unfinished_queue_and_clears_when_finished(self):
        first, second, third = ("https://youtu.be/first", "https://youtu.be/second",
                                "https://soundcloud.com/artist/third")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "queue.json"
            player = FakePlayer()
            player.playlist = [{"id": 1, "filename": first},
                               {"id": 2, "filename": second, "current": True},
                               {"id": 3, "filename": third}]
            player.time_pos = 42
            store = musicbox.QueueStore(path, "unused")
            with patch.object(musicbox, "mpv_command", player):
                store.snapshot(True)
            saved = json.loads(path.read_text())
            self.assertEqual(saved["items"], [second, third])  # played entry is dropped
            self.assertEqual(saved["position"], 42)
            self.assertFalse(saved["paused"])
            self.assertTrue(saved["autoplay"])
            player.pause = True
            player.playlist[1].pop("current")
            player.playlist[0]["current"] = True
            with patch.object(musicbox, "mpv_command", player):
                store.snapshot(False)
            saved = json.loads(path.read_text())
            self.assertEqual(saved["items"], [first, second, third])
            self.assertTrue(saved["paused"])
            self.assertFalse(saved["autoplay"])
            for item in player.playlist:
                item.pop("current", None)
            with patch.object(musicbox, "mpv_command", player):
                store.snapshot(False)
            self.assertEqual(json.loads(path.read_text())["items"], [])  # finished queue

    def test_queue_snapshot_never_overwrites_saved_queue_for_pristine_player(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "queue.json"
            sentinel = b'{"version":1,"items":["https://youtu.be/saved"],"position":7,"paused":false,"autoplay":false}\n'
            path.write_bytes(sentinel)
            store = musicbox.QueueStore(path, "unused")
            with patch.object(musicbox, "mpv_command", FakePlayer()):
                store.snapshot(True)  # boot window: empty playlist must not wipe the file
            self.assertEqual(path.read_bytes(), sentinel)
            with patch.object(musicbox, "mpv_command", side_effect=OSError("player down")):
                store.snapshot(True)
            self.assertEqual(path.read_bytes(), sentinel)

    def test_queue_restore_reloads_seeks_pauses_and_resnapshots(self):
        first, second = "https://youtu.be/first", "https://soundcloud.com/artist/second"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "queue.json"
            path.write_text(json.dumps({"version": 1, "items": [first, second], "position": 30,
                                         "paused": True, "autoplay": True}))
            player = FakePlayer()
            player.duration_errors = 2  # seek must wait out stream resolution, not abort
            store = musicbox.QueueStore(path, "unused")
            autoplay = musicbox.Autoplay("unused", threading.Lock(), Mock())
            with patch.object(musicbox, "mpv_command", player):
                thread = store.restore(autoplay, autoplay.lock)
                self.assertIsNotNone(thread)
                thread.join(timeout=10)
            self.assertFalse(thread.is_alive())
            self.assertEqual([c for c in player.commands if c[0] == "loadfile"],
                             [["loadfile", first, "replace"], ["loadfile", second, "append"]])
            self.assertIn(["set_property", "pause", True], player.commands)
            self.assertIn(["set_property", "time-pos", 30], player.commands)
            self.assertTrue(autoplay.enabled)
            saved = json.loads(path.read_text())  # the finished restore re-snapshots reality
            self.assertEqual(saved["items"], [first, second])
            self.assertEqual(saved["position"], 30)
            self.assertTrue(saved["paused"])

    def test_queue_restore_ignores_corrupt_state_and_busy_player(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "queue.json"
            store = musicbox.QueueStore(path, "unused")
            autoplay = musicbox.Autoplay("unused", threading.Lock(), Mock())
            player = FakePlayer()
            with patch.object(musicbox, "mpv_command", player):
                self.assertIsNone(store.restore(autoplay, autoplay.lock))  # no file yet
                path.write_text("not json")
                self.assertIsNone(store.restore(autoplay, autoplay.lock))
                path.write_text(json.dumps({"items": ["https://example.com/nope"], "position": None,
                                            "paused": False, "autoplay": False}))
                self.assertIsNone(store.restore(autoplay, autoplay.lock))
                path.write_text(json.dumps({"items": [], "position": None,
                                            "paused": False, "autoplay": False}))
                self.assertIsNone(store.restore(autoplay, autoplay.lock))
                path.write_text(json.dumps({"items": ["https://youtu.be/saved"], "position": -5,
                                            "paused": False, "autoplay": False}))
                self.assertIsNone(store.restore(autoplay, autoplay.lock))
                path.write_text(json.dumps({"items": ["https://youtu.be/saved"], "position": None,
                                            "paused": False, "autoplay": False}))
                player.playlist.append({"id": 1, "filename": "https://youtu.be/busy", "current": True})
                self.assertIsNone(store.restore(autoplay, autoplay.lock))
            self.assertEqual([c for c in player.commands if c[0] == "loadfile"], [])
            self.assertFalse(autoplay.enabled)

    def test_queue_actions_persist_and_stop_clears(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "queue.json"
            player = FakePlayer()
            handler = musicbox.make_handler("unused", b"musicbox", state_path=path)
            server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            headers = {"Content-Type": "application/json", "X-Musicbox": "1", "Remote-User": "lucy"}

            def post(data):
                request = Request(base + "/api/control", data=json.dumps(data).encode(), headers=headers)
                with urlopen(request) as response:
                    self.assertEqual(response.status, 200)

            try:
                with patch.object(musicbox, "mpv_command", player):
                    post({"action": "play", "url": "https://youtu.be/first"})
                    self.assertEqual(json.loads(path.read_text())["items"], ["https://youtu.be/first"])
                    post({"action": "queue", "url": "https://youtu.be/second"})
                    self.assertEqual(json.loads(path.read_text())["items"],
                                     ["https://youtu.be/first", "https://youtu.be/second"])
                    post({"action": "stop"})
                    self.assertEqual(json.loads(path.read_text())["items"], [])
            finally:
                server.shutdown()
                server.server_close()
                thread.join()

    def test_title_lookup_is_background_cached_and_bounded(self):
        class FakeResponse:
            def __enter__(self):
                return self
            def __exit__(self, *_args):
                pass
            def read(self, size):
                self.size = size
                return b'{"title":"  Test  song  "}'

        class FakeOpener:
            def open(self, request, timeout):
                self.url = request.full_url
                self.timeout = timeout
                return FakeResponse()

        resolver = musicbox.TitleResolver()
        resolver.opener = FakeOpener()
        url = "https://soundcloud.com/artist/track"
        self.assertIsNone(resolver.title(url))
        resolver.executor.shutdown(wait=True)
        self.assertEqual(resolver.title(url), "Test song")
        self.assertTrue(resolver.opener.url.startswith("https://soundcloud.com/oembed?"))
        self.assertEqual(resolver.opener.timeout, 4)
        self.assertIsNone(resolver.title("https://127.0.0.1/"))
        self.assertEqual(musicbox.fallback_title("https://youtu.be/abc?secret=hidden"), "YouTube · abc")
        self.assertEqual(musicbox.fallback_title("http://10.8.0.108:8000/Fotze.mp3"), "LAN · Fotze")
        self.assertEqual(musicbox.fallback_title("http://192.168.1.20:8000/song.flac"), "Unbekannter Titel")

    def test_search_uses_flat_provider_search_and_cache(self):
        search = musicbox.Search()
        for source, prefix, url, thumbnail in (
            ("youtube", "ytsearch10", "https://www.youtube.com/watch?v=abc", "https://i.ytimg.com/vi/abc/hqdefault.jpg"),
            ("soundcloud", "scsearch10", "https://soundcloud.com/artist/track", "https://i1.sndcdn.com/artworks-test-large.jpg"),
        ):
            entry = {"url": url, "title": "  A  song ", "uploader": " Artist ", "duration": 120,
                     "thumbnails": [{"url": thumbnail}]}

            def fake_run(command, **kwargs):
                self.assertEqual(command[-2:], ["--", prefix + ":artist & song"])
                self.assertIn("--flat-playlist", command)
                self.assertIn("--ignore-config", command)
                self.assertIn("--no-cache-dir", command)
                self.assertEqual(kwargs["timeout"], 25)
                self.assertEqual(kwargs["stderr"], musicbox.subprocess.DEVNULL)
                self.assertTrue(kwargs["check"])
                self.assertNotIn("shell", kwargs)
                kwargs["stdout"].write(json.dumps({"entries": [entry]}).encode())

            with self.subTest(source=source), patch.object(musicbox.subprocess, "run", side_effect=fake_run) as run:
                expected = [{"url": url, "title": "A song", "author": "Artist", "thumbnail": thumbnail, "duration": 120}]
                self.assertEqual(search.search(source, " artist  & song "), expected)
                self.assertEqual(search.search(source, "artist & song"), expected)
                run.assert_called_once()

    def test_search_validates_input_before_starting_extractor(self):
        with patch.object(musicbox.subprocess, "run") as run:
            for source, query in (
                ("other", "song"), ([], "song"), ("youtube", ""), ("youtube", "   "),
                ("youtube", "x" * 201), ("youtube", "song\ninjection"), ("youtube", None),
            ):
                with self.subTest(source=source, query=query), self.assertRaises(ValueError):
                    musicbox.Search().search(source, query)
            run.assert_not_called()

    def test_search_rejects_invalid_limits_before_starting_extractor(self):
        with patch.object(musicbox.subprocess, "run") as run:
            for limit in (0, 26, -1, True, "10", None, 2.5):
                with self.subTest(limit=limit), self.assertRaises(ValueError):
                    musicbox.Search().search("youtube", "song", limit)
            run.assert_not_called()

    def test_search_results_limit_keeps_default_ten(self):
        many = [{"url": f"https://youtu.be/song{index}", "title": "Song"} for index in range(30)]
        self.assertEqual(len(musicbox.Search.results("youtube", many)), 10)
        limited = musicbox.Search.results("youtube", many, limit=25)
        self.assertEqual(len(limited), 25)
        self.assertEqual(limited[0]["url"], "https://youtu.be/song0")
        self.assertEqual(limited[-1]["url"], "https://youtu.be/song24")

    def test_search_limit_provider_argument_and_cache_separation(self):
        for source, default_prefix, limit_prefix, url, thumbnail in (
            ("youtube", "ytsearch10", "ytsearch25", "https://www.youtube.com/watch?v=abc", "https://i.ytimg.com/vi/abc/hqdefault.jpg"),
            ("soundcloud", "scsearch10", "scsearch25", "https://soundcloud.com/artist/track", "https://i1.sndcdn.com/artworks-test-large.jpg"),
        ):
            entry = {"url": url, "title": "A song", "uploader": "Artist", "duration": 120,
                     "thumbnails": [{"url": thumbnail}]}
            expected = [{"url": url, "title": "A song", "author": "Artist", "thumbnail": thumbnail, "duration": 120}]
            prefixes = []

            def fake_run(command, **kwargs):
                self.assertEqual(command[-2], "--")
                prefixes.append(command[-1].split(":", 1)[0])
                kwargs["stdout"].write(json.dumps({"entries": [entry]}).encode())

            search = musicbox.Search()
            with self.subTest(source=source), patch.object(musicbox.subprocess, "run", side_effect=fake_run) as run:
                self.assertEqual(search.search(source, "artist & song"), expected)
                self.assertEqual(search.search(source, "artist & song"), expected)
                self.assertEqual(search.search(source, "artist & song", 25), expected)
                self.assertEqual(search.search(source, "artist & song", 25), expected)
                self.assertEqual(search.search(source, "artist & song", 10), expected)
                self.assertEqual(prefixes, [default_prefix, limit_prefix])
                self.assertEqual(run.call_count, 2)

    def test_search_results_reject_unsafe_urls_and_normalize_metadata(self):
        valid = {"url": "https://youtu.be/abc", "title": "<script>alert(1)</script>",
                 "thumbnail": "https://127.0.0.1/private", "duration": float("nan")}
        entries = [
            None, {"url": "file:///etc/passwd", "title": "Bad"},
            {"url": "https://youtube.com.evil.test/watch?v=x", "title": "Bad"},
            {"url": "https://soundcloud.com/artist/track", "title": "Wrong provider"},
            {"url": "https://youtu.be/missing-title"},
            valid, valid,
            {"url": "https://youtu.be/second", "title": "Second", "duration": True,
             "thumbnails": [{"url": "https://i.ytimg.com/vi/abc/default.jpg"}, {"url": "https://i.ytimg.com.evil.test/a"}]},
        ]
        results = musicbox.Search.results("youtube", entries)
        self.assertEqual(len(results), 2)
        self.assertEqual(results[0]["title"], valid["title"])
        self.assertIsNone(results[0]["thumbnail"])
        self.assertIsNone(results[0]["duration"])
        self.assertIsNone(results[1]["duration"])
        self.assertEqual(results[1]["thumbnail"], "https://i.ytimg.com/vi/abc/default.jpg")
        for url in (
            "http://i.ytimg.com/a", "https://i.ytimg.com@127.0.0.1/a",
            "https://i.ytimg.com:8080/a", "https://i.ytimg.com/a\nb",
            "https://i.ytimg.com.evil.test/a", "data:image/svg+xml,bad", None,
        ):
            with self.subTest(url=url):
                self.assertFalse(musicbox.valid_thumbnail(url))
        many = [{"url": f"https://youtu.be/{index}", "title": "Song"} for index in range(20)]
        self.assertEqual(len(musicbox.Search.results("youtube", many)), 10)

    def test_search_failures_release_slots_and_are_not_cached(self):
        search = musicbox.Search()
        for error in (
            OSError("not installed"), musicbox.subprocess.TimeoutExpired("yt-dlp", 25),
            musicbox.subprocess.CalledProcessError(1, "yt-dlp"),
        ):
            with patch.object(musicbox.subprocess, "run", side_effect=error), self.assertRaisesRegex(RuntimeError, "nicht verfügbar"):
                search.search("youtube", "song")
            self.assertEqual(len(search.cache), 0)
        self.assertTrue(search.slots.acquire(blocking=False))
        self.assertTrue(search.slots.acquire(blocking=False))
        with patch.object(musicbox.subprocess, "run") as run, self.assertRaisesRegex(RuntimeError, "ausgelastet"):
            search.search("youtube", "song")
        run.assert_not_called()
        search.slots.release()
        search.slots.release()

    def test_search_response_limits_and_cache_expiry(self):
        search = musicbox.Search()
        for data in (b"not json", b'{"entries":null}', b"[]", b"x" * (2 * 1024 * 1024 + 1)):
            def fake_run(_command, **kwargs):
                kwargs["stdout"].write(data)
            with patch.object(musicbox.subprocess, "run", side_effect=fake_run), self.assertRaises(RuntimeError):
                search.search("youtube", "song")

        def empty_run(_command, **kwargs):
            kwargs["stdout"].write(b'{"entries":[]}')
        with patch.object(musicbox.subprocess, "run", side_effect=empty_run) as run:
            for index in range(51):
                self.assertEqual(search.search("youtube", f"song {index}"), [])
            self.assertEqual(len(search.cache), 50)
            self.assertNotIn(("youtube", "song 0", 10), search.cache)
            search.search("youtube", "song 50")
            self.assertEqual(run.call_count, 51)
            search.cache[("youtube", "song 50", 10)] = (0, [])
            search.search("youtube", "song 50")
            self.assertEqual(run.call_count, 52)

    def test_search_http_endpoint(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), musicbox.make_handler("unused", b"musicbox"))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"
        try:
            with patch.object(musicbox.Search, "search", return_value=[{"title": "Song"}]) as search, patch.object(musicbox, "mpv_command") as mpv:
                with urlopen(base + "/manifest.webmanifest") as response:
                    manifest = json.load(response)
                    self.assertEqual(response.headers["Content-Type"], "application/manifest+json; charset=utf-8")
                    self.assertEqual(manifest["display"], "standalone")
                    self.assertIn("maskable", manifest["icons"][1]["purpose"])
                with urlopen(base + "/musicbox-icon.svg") as response:
                    self.assertIn(b"<svg", response.read())
                with self.assertRaises(HTTPError) as response:
                    urlopen(base + "/live")
                self.assertEqual(response.exception.code, 404)
                response.exception.close()
                with urlopen(base + "/api/search?" + urlencode({"source": "soundcloud", "q": "artist & title"})) as response:
                    self.assertEqual(json.load(response), {"items": [{"title": "Song"}]})
                    self.assertEqual(response.headers["Cache-Control"], "no-store")
                    self.assertIn("img-src https://*.ytimg.com https://*.sndcdn.com", response.headers["Content-Security-Policy"])
                    self.assertEqual(response.headers["Referrer-Policy"], "no-referrer")
                search.assert_called_once_with("soundcloud", "artist & title", 10)
                with urlopen(base + "/api/search?" + urlencode({"source": "youtube", "q": "song", "limit": 25})) as response:
                    self.assertEqual(json.load(response), {"items": [{"title": "Song"}]})
                search.assert_called_with("youtube", "song", 25)
                self.assertEqual(search.call_count, 2)
                mpv.assert_not_called()
            for error, status in ((ValueError("Bad query"), 400), (RuntimeError("Search unavailable"), 503)):
                with patch.object(musicbox.Search, "search", side_effect=error), self.assertRaises(HTTPError) as response:
                    urlopen(base + "/api/search")
                self.assertEqual(response.exception.code, status)
                response.exception.close()
            for limit in ("abc", 0, 26):
                with self.subTest(limit=limit), self.assertRaises(HTTPError) as response:
                    urlopen(base + "/api/search?" + urlencode({"source": "youtube", "q": "song", "limit": limit}))
                self.assertEqual(response.exception.code, 400)
                response.exception.close()
            with self.assertRaises(HTTPError) as response:
                urlopen(base + "/api/search?a=1&b=2&c=3&d=4&e=5")
            self.assertEqual(response.exception.code, 400)
            response.exception.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_eq_state_parse_and_drift_guard(self):
        self.assertEqual(musicbox.parse_eq_state(json.dumps(musicbox.EQ_DEFAULTS)), musicbox.EQ_DEFAULTS)
        self.assertEqual(
            musicbox.eq_lavfi(musicbox.EQ_DEFAULTS),
            "@meter:lavfi=[equalizer=f=70:t=q:w=1.2:g=3,equalizer=f=250:t=q:w=1.2:g=-1.5,"
            "equalizer=f=3000:t=q:w=1.2:g=1.5,equalizer=f=10000:t=q:w=1.2:g=0,"
            + musicbox._rta_graph() + "]",
        )
        graph = musicbox.eq_lavfi(musicbox.EQ_DEFAULTS)
        self.assertIn("asplit=32[main][t0][t1]", graph)
        self.assertIn("bandpass=f=1002:width_type=o:w=1", graph)
        self.assertIn("amerge=inputs=32", graph)
        self.assertTrue(graph.endswith("pan=stereo|c0=c0|c1=c1]"))
        self.assertEqual(len(musicbox.RTA_FREQS), 31)
        self.assertEqual(musicbox.RTA_FREQS[0], 20)
        self.assertEqual(musicbox.RTA_FREQS[-1], 20000)
        self.assertEqual(musicbox.autogain_boost(-30.0), 9.0)
        self.assertEqual(musicbox.autogain_boost(-20.0), 2.0)
        self.assertEqual(musicbox.autogain_boost(-19.5), 1.5)
        self.assertEqual(musicbox.autogain_boost(-18.5), 0.0)
        boosted_graph = musicbox.eq_lavfi(musicbox.EQ_DEFAULTS, auto_gain=6.0)
        self.assertIn(",volume=6dB,asplit=32", boosted_graph)

        def mutated(mutate):
            state = json.loads(json.dumps(musicbox.EQ_DEFAULTS))
            mutate(state)
            return state

        bypassed = mutated(lambda s: s.update(enabled=False))
        self.assertEqual(musicbox.eq_lavfi(bypassed), "@meter:lavfi=[" + musicbox._rta_graph() + "]")
        bypassed_hpf = mutated(lambda s: (s.update(enabled=False), s["hpf"].update(enabled=True, freq=100)))
        bypassed_graph = musicbox.eq_lavfi(bypassed_hpf)
        self.assertTrue(bypassed_graph.startswith("@meter:lavfi=[highpass=f=100,"))
        self.assertNotIn("equalizer=", bypassed_graph, "bypass drops the PEQ bands but keeps the HPF")
        with_hpf = mutated(lambda s: s["hpf"].update(enabled=True, freq=100))
        self.assertTrue(musicbox.eq_lavfi(with_hpf).startswith("@meter:lavfi=[highpass=f=100,"))
        narrow = mutated(lambda s: s["bands"][0].update(q=0.7))
        self.assertIn("equalizer=f=70:t=q:w=0.7:g=3", musicbox.eq_lavfi(narrow))
        for spec in (
            "", "{}", "bass=3,mids=-1.5,presence=1.5",
            json.dumps(mutated(lambda s: s["bands"][0].update(gain=99))),
            json.dumps(mutated(lambda s: s.update(enabled="yes"))),
            json.dumps(mutated(lambda s: s["hpf"].update(freq=10))),
            json.dumps(mutated(lambda s: s["hpf"].update(freq=1500))),
            json.dumps(mutated(lambda s: s["bands"][1].update(type="shelf"))),
            json.dumps(mutated(lambda s: s["bands"][0].update(freq=10))),
            json.dumps(mutated(lambda s: s["bands"][0].update(q=1.27))),
            json.dumps(mutated(lambda s: s["bands"].pop())),
        ):
            with self.subTest(spec=spec), self.assertRaises(ValueError):
                musicbox.parse_eq_state(spec)

    def test_live_page_eq_action_and_meter(self):
        commands = []
        properties = {
            "playlist": [], "idle-active": False, "pause": False, "volume": 50,
            "af-metadata/meter": {
                "lavfi.astats.1.Peak_level": "-6.0", "lavfi.astats.1.RMS_level": "-9.0",
                "lavfi.astats.2.Peak_level": "-20.0", "lavfi.astats.2.RMS_level": "-23.0",
            },
        }

        def fake_mpv(_socket, command):
            commands.append(command)
            return properties.get(command[-1])

        handler = musicbox.make_handler("unused", b"musicbox", live_html=b"<html>live</html>")
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"
        headers = {"Content-Type": "application/json", "X-Musicbox": "1", "Remote-User": "lucy"}

        def post(data, guest=False):
            request_headers = {k: v for k, v in headers.items() if not guest or k != "Remote-User"}
            request = Request(base + "/api/control", data=json.dumps(data).encode(),
                                headers=request_headers, method="POST")
            try:
                with urlopen(request) as response:
                    return response.status
            except HTTPError as error:
                code = error.code
                error.close()
                return code

        def status():
            with urlopen(base + "/api/status") as response:
                return json.load(response)

        def meter():
            with urlopen(base + "/api/meter") as response:
                return json.load(response)

        try:
            with patch.object(musicbox, "mpv_command", fake_mpv):
                with urlopen(base + "/live") as response:
                    self.assertEqual(response.read(), b"<html>live</html>")
                    self.assertTrue(response.headers["Content-Type"].startswith("text/html"))
                with urlopen(base + "/") as response:
                    self.assertEqual(response.read(), b"musicbox")
                with self.assertRaises(HTTPError) as response:
                    urlopen(base + "/live/")
                self.assertEqual(response.exception.code, 404)
                response.exception.close()
                # Volume 50 compensates by -6.02 dB in the meter conversion.
                state = status()
                self.assertEqual(state["eq"], musicbox.EQ_DEFAULTS)
                self.assertEqual(state["meter"], {"peak_l": -12.0, "peak_r": -26.0, "rms_l": -15.0, "rms_r": -29.0})
                properties["pause"] = True
                self.assertIsNone(status()["meter"], "paused players serve a stale astats snapshot")
                properties["pause"] = False
                properties["volume"] = 0
                self.assertEqual(status()["meter"]["peak_l"], -60.0)
                properties["volume"] = 50
                properties["af-metadata/meter"] = {"lavfi.astats.1.Peak_level": "-inf", "lavfi.astats.1.RMS_level": "-inf"}
                mono = status()["meter"]
                self.assertEqual((mono["peak_l"], mono["peak_r"]), (-60.0, -60.0))
                self.assertFalse(status()["clip"])
                self.assertEqual(meter(), {"meter": mono, "clip": False, "rta": None, "autogain": {"enabled": True, "db": 0.0}})
                properties["af-metadata/meter"] = {"lavfi.astats.1.Peak_level": "6.0", "lavfi.astats.2.Peak_level": "3.0",
                                                   "lavfi.astats.1.RMS_level": "-9.0", "lavfi.astats.2.RMS_level": "-12.0"}
                self.assertTrue(meter()["clip"])
                self.assertTrue(status()["clip"])
                properties["af-metadata/meter"] = {f"lavfi.astats.{i}.RMS_level": "-20.0" for i in range(3, 34)}
                properties["af-metadata/meter"]["lavfi.astats.18.RMS_level"] = "-6.0"
                rta = meter()["rta"]
                self.assertEqual(len(rta), 31)
                self.assertEqual(rta[0], -26.0)
                self.assertEqual(rta[15], -12.0)  # ch18 = band 15, -6.0 raw - 6.02 volume compensation
                properties["af-metadata/meter"] = {}
                self.assertIsNone(status()["meter"])
                self.assertFalse(status()["clip"])
                self.assertEqual(meter(), {"meter": None, "clip": False, "rta": None, "autogain": {"enabled": True, "db": 0.0}})
                # WebSocket push: handshake + first meter frame
                ws_key = base64.b64encode(b"0123456789abcdef").decode()
                expected_accept = base64.b64encode(
                    hashlib.sha1((ws_key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
                with socket.create_connection(("127.0.0.1", server.server_port), timeout=5) as conn:
                    conn.sendall((f"GET /api/ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\n"
                                  f"Connection: Upgrade\r\nSec-WebSocket-Key: {ws_key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
                    buf = b""
                    while b"\r\n\r\n" not in buf:
                        chunk = conn.recv(4096)
                        self.assertTrue(chunk, "websocket handshake closed early")
                        buf += chunk
                    head, _, buf = buf.partition(b"\r\n\r\n")
                    self.assertIn(b"101", head.splitlines()[0])
                    self.assertIn(expected_accept.encode(), head)
                    frame = buf
                    while len(frame) < 2:
                        frame += conn.recv(4096)
                    length, offset = frame[1] & 0x7F, 2
                    if length == 126:
                        while len(frame) < 4:
                            frame += conn.recv(4096)
                        length, offset = struct.unpack(">H", frame[2:4])[0], 4
                    while len(frame) < offset + length:
                        frame += conn.recv(4096)
                    ws_payload = json.loads(frame[offset:offset + length])
                    self.assertIn("meter", ws_payload)
                    self.assertIn("rta", ws_payload)
                    self.assertEqual(ws_payload["volume"], 50)
                    self.assertEqual(ws_payload["eq"]["bands"][0]["gain"], 3.0)
                properties["af-metadata/meter"] = {"lavfi.astats.1.Peak_level": "nan"}
                self.assertIsNone(status()["meter"])
                # A valid eq rebuilds the whole @meter graph and is echoed in status.
                eq_value = json.loads(json.dumps(musicbox.EQ_DEFAULTS))
                eq_value["bands"][0]["gain"] = 6
                eq_value["bands"][2]["gain"] = -3
                self.assertEqual(post({"action": "eq", "value": eq_value}), 200)
                self.assertEqual(commands[-1], ["set_property", "af",
                    "@meter:lavfi=[equalizer=f=70:t=q:w=1.2:g=6,equalizer=f=250:t=q:w=1.2:g=-1.5,"
                    "equalizer=f=3000:t=q:w=1.2:g=-3,equalizer=f=10000:t=q:w=1.2:g=0,"
                    + musicbox._rta_graph() + "]"])
                self.assertEqual(status()["eq"], eq_value)

                def mutated(mutate):
                    state = json.loads(json.dumps(eq_value))
                    mutate(state)
                    return state

                for bad in (
                    mutated(lambda s: s.pop("bands")), mutated(lambda s: s.update(extra=0)),
                    mutated(lambda s: s.update(enabled="yes")),
                    mutated(lambda s: s["bands"][0].update(gain=True)),
                    mutated(lambda s: s["bands"][0].update(gain=21)),
                    mutated(lambda s: s["bands"][0].update(gain=0.3)),
                    mutated(lambda s: s["bands"][0].update(gain="3")),
                    mutated(lambda s: s["bands"][0].update(gain=float("nan"))),
                    mutated(lambda s: s["bands"][0].update(q=0.07)),
                    mutated(lambda s: s["bands"][0].update(freq=10)),
                    mutated(lambda s: s["bands"][1].update(type="shelf")),
                    mutated(lambda s: s["bands"][0].update(type="bell")),
                    mutated(lambda s: s["bands"].pop()),
                    mutated(lambda s: s["hpf"].update(freq=5000)),
                    [6, 0, -3], None, 50,
                ):
                    before = [c for c in commands if c[:2] == ["set_property", "af"]]
                    self.assertEqual(post({"action": "eq", "value": bad}), 400, repr(bad))
                    self.assertEqual([c for c in commands if c[:2] == ["set_property", "af"]], before,
                                     "invalid eq must not reach the player: " + repr(bad))
                self.assertEqual(status()["eq"], eq_value)
                # Guests get 403 before validation even runs.
                before = [c for c in commands if c[:2] == ["set_property", "af"]]
                self.assertEqual(post({"action": "eq", "value": {"bass": "bad"}}, guest=True), 403)
                self.assertEqual([c for c in commands if c[:2] == ["set_property", "af"]], before)
                # A player restart reloads the Nix defaults; status must follow.
                with patch.object(musicbox.subprocess, "run") as restart:
                    self.assertEqual(post({"action": "restart"}), 200)
                    restart.assert_called_once()
                self.assertEqual(status()["eq"], musicbox.EQ_DEFAULTS)
                self.assertEqual(status()["autogain"], {"enabled": True, "db": 0.0})
                self.assertEqual(post({"action": "autogain", "value": False}), 200)
                self.assertFalse(status()["autogain"]["enabled"])
                self.assertEqual(post({"action": "autogain", "value": "yes"}), 400)
                self.assertEqual(post({"action": "autogain", "value": True}), 200)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_identity_is_only_accepted_from_the_gateway(self):
        handler = object.__new__(musicbox.make_handler("unused", b"musicbox"))
        handler.headers = {"Remote-User": "lucy"}
        for address, expected in (("10.8.0.1", "lucy"), ("127.0.0.1", "lucy"), ("10.8.0.100", None)):
            handler.client_address = (address, 1234)
            self.assertEqual(handler.user(), expected)
        handler.client_address = ("127.0.0.1", 1234)
        for user in ("", "  ", "x" * 201, "lucy\nforged"):
            handler.headers = {"Remote-User": user}
            self.assertIsNone(handler.user())

    def test_guests_can_only_append_tracks(self):
        commands = []
        properties = {"playlist": [], "idle-active": False}
        def fake_mpv(_socket, command):
            commands.append(command)
            return properties.get(command[-1])

        server = ThreadingHTTPServer(("127.0.0.1", 0), musicbox.make_handler("unused", b"musicbox"))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"
        headers = {"Content-Type": "application/json", "X-Musicbox": "1"}
        try:
            with patch.object(musicbox, "mpv_command", fake_mpv):
                with urlopen(base + "/api/status") as response:
                    state = json.load(response)
                self.assertIsNone(state["user"])
                self.assertEqual(state["permissions"], {"queue": True, "control": False})
                for action in ("play", "pause", "stop", "next", "previous", "clear-queue", "autoplay",
                               "volume", "eq", "play-item", "remove-item", "move-up", "move-down", "seek", "restart"):
                    before = list(commands)
                    request = Request(base + "/api/control", data=json.dumps({
                        "action": action, "url": "https://youtu.be/song", "id": 0, "value": 50,
                    }).encode(), headers=headers)
                    with self.assertRaises(HTTPError) as response:
                        urlopen(request)
                    self.assertEqual(response.exception.code, 403, action)
                    response.exception.close()
                    self.assertEqual(commands, before, action + " must not touch the player")
                request = Request(base + "/api/control", data=b'{"action":"queue","url":"https://youtu.be/song"}', headers=headers)
                with urlopen(request) as response:
                    self.assertEqual(response.status, 200)
                self.assertEqual(commands[-1], ["loadfile", "https://youtu.be/song", "append-play"])
                with urlopen(Request(base + "/api/status", headers={"Remote-User": "lucy"})) as response:
                    state = json.load(response)
                self.assertEqual(state["user"], "lucy")
                self.assertEqual(state["permissions"], {"queue": True, "control": True})
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_http_and_mpv_commands(self):
        commands = []
        playlist = [
            {"id": 10, "filename": "https://youtu.be/first", "current": True},
            {"id": 20, "filename": "https://soundcloud.com/artist/second-track"},
            {"id": 30, "filename": "https://youtu.be/third"},
            {"id": 40, "filename": "https://youtu.be/fourth"},
        ]
        properties = {"pause": False, "idle-active": False, "volume": 70, "playlist": playlist,
                      "media-title": "Current", "duration": 120, "time-pos": 20, "seekable": True}

        def fake_mpv(_socket, command):
            commands.append(command)
            return properties.get(command[-1])

        server = ThreadingHTTPServer(("127.0.0.1", 0), musicbox.make_handler("unused", b"musicbox"))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"

        def post(data, headers=None):
            request = Request(base + "/api/control", data=json.dumps(data).encode(), headers=headers or {}, method="POST")
            try:
                with urlopen(request) as response:
                    return response.status
            except HTTPError as error:
                with error:
                    return error.code

        try:
            with patch.object(musicbox, "mpv_command", fake_mpv), patch.object(musicbox.TitleResolver, "title", return_value=None):
                headers = {"Content-Type": "application/json", "X-Musicbox": "1", "Remote-User": "lucy"}
                self.assertEqual(post({"action": "stop"}), 403)
                self.assertEqual(post({"action": "play", "url": "https://127.0.0.1/"}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": True}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": 101}, headers), 400)
                with urlopen(base + "/api/status") as response:
                    self.assertIs(json.load(response)["autoplay"], False)
                self.assertEqual(post({"action": "autoplay", "value": 1}, headers), 400)
                self.assertEqual(post({"action": "autoplay", "value": True}, headers), 200)
                self.assertEqual(post({"action": "play", "url": "https://youtu.be/abc"}, headers), 200)
                self.assertEqual(post({"action": "queue", "url": "https://soundcloud.com/a/b"}, headers), 200)
                self.assertEqual(commands[-4:], [["loadfile", "https://youtu.be/abc", "replace"], ["set_property", "pause", False], ["get_property", "idle-active"], ["loadfile", "https://soundcloud.com/a/b", "append-play"]])
                properties["idle-active"] = True
                self.assertEqual(post({"action": "queue", "url": "https://youtu.be/idle"}, headers), 200)
                self.assertEqual(commands[-2:], [["loadfile", "https://youtu.be/idle", "append-play"], ["set_property", "pause", False]])
                properties["idle-active"] = False
                with urlopen(base + "/api/status") as response:
                    status = json.load(response)
                    self.assertFalse(status["idle"])
                    self.assertEqual(status["items"][0], {"id": 10, "title": "Current", "current": True, "played": False})
                    self.assertEqual(status["items"][1]["title"], "SoundCloud · artist – second track")
                    self.assertEqual(status["duration"], 120)
                    self.assertTrue(status["seekable"])
                    self.assertIs(status["autoplay"], True)
                self.assertEqual(post({"action": "autoplay", "value": False}, headers), 200)
                with urlopen(base + "/api/status") as response:
                    self.assertIs(json.load(response)["autoplay"], False)
                with patch.object(musicbox.subprocess, "run") as restart:
                    self.assertEqual(post({"action": "restart"}, headers), 200)
                    restart.assert_called_once_with(
                        ["systemctl", "restart", "musicbox-player.service"],
                        check=True, timeout=20, stdout=musicbox.subprocess.DEVNULL,
                        stderr=musicbox.subprocess.DEVNULL,
                    )
                with patch.object(musicbox.subprocess, "run", side_effect=musicbox.subprocess.TimeoutExpired("systemctl", 20)):
                    self.assertEqual(post({"action": "restart"}, headers), 503)
                self.assertEqual(post({"action": "remove-item", "id": 10}, headers), 400)
                self.assertEqual(post({"action": "remove-item", "id": 999}, headers), 400)
                self.assertEqual(post({"action": "remove-item", "id": True}, headers), 400)
                self.assertEqual(post({"action": "move-up", "id": 20}, headers), 400)
                self.assertEqual(post({"action": "move-down", "id": 40}, headers), 400)
                self.assertEqual(post({"action": "move-up", "id": 30}, headers), 200)
                self.assertEqual(commands[-1], ["playlist-move", 2, 1])
                self.assertEqual(post({"action": "move-down", "id": 20}, headers), 200)
                self.assertEqual(commands[-1], ["playlist-move", 2, 1])
                self.assertEqual(post({"action": "remove-item", "id": 30}, headers), 200)
                self.assertEqual(commands[-1], ["playlist-remove", 2])
                self.assertEqual(post({"action": "play-item", "id": 20}, headers), 200)
                self.assertEqual(commands[-2:], [["playlist-play-index", 1], ["set_property", "pause", False]])
                self.assertEqual(post({"action": "seek", "value": 60}, headers), 200)
                self.assertEqual(commands[-1], ["set_property", "time-pos", 60])
                for bad in (-1, 121, True, float("nan"), "5"):
                    self.assertEqual(post({"action": "seek", "value": bad}, headers), 400)
                properties["seekable"] = False
                self.assertEqual(post({"action": "seek", "value": 10}, headers), 400)
                self.assertEqual(post({"action": "clear-queue"}, headers), 200)
                self.assertEqual([cmd for cmd in commands if cmd[0] == "playlist-remove"][-3:], [["playlist-remove", 3], ["playlist-remove", 2], ["playlist-remove", 1]])
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_bandcamp_valid_url_track_url_and_fallback(self):
        for url in (
            "https://artist.bandcamp.com/track/my-song",
            "https://artist.bandcamp.com/album/my-album",
            "https://bandcamp.com/track/my-song",
            "https://www.bandcamp.com/track/my-song",
            "https://artist.bandcamp.com/track/my-song?from=search",
        ):
            with self.subTest(url=url):
                self.assertTrue(musicbox.valid_url(url))
        for url in (
            "https://evilbandcamp.com/track/my-song",
            "https://bandcamp.com.evil.test/track/my-song",
            "https://artist.bandcamp.com/discover",
            "https://artist.bandcamp.com/",
            "https://bandcamp.com/",
            "https://artist.bandcamp.com/track/a/b",
            "https://artist.bandcamp.com/track/",
            "http://artist.bandcamp.com/track/my-song",
        ):
            with self.subTest(url=url):
                self.assertFalse(musicbox.valid_url(url))
                self.assertIsNone(musicbox.track_url(url))
        for url, expected in (
            ("https://artist.bandcamp.com/track/my-song", "https://artist.bandcamp.com/track/my-song"),
            ("https://artist.bandcamp.com/album/my-album?from=search", "https://artist.bandcamp.com/album/my-album"),
            ("https://bandcamp.com/track/my-song?si=x", "https://bandcamp.com/track/my-song"),
            ("https://www.bandcamp.com/track/my-song", "https://www.bandcamp.com/track/my-song"),
            ("https://artist.bandcamp.com/track/my-song?from=search", "https://artist.bandcamp.com/track/my-song"),
        ):
            with self.subTest(url=url):
                self.assertEqual(musicbox.track_url(url), expected)
        self.assertEqual(musicbox.fallback_title("https://artist.bandcamp.com/track/my-cool-song"),
                         "Bandcamp · artist – my cool song")
        self.assertEqual(musicbox.fallback_title("https://artist.bandcamp.com/album/great-album?from=search"),
                         "Bandcamp · artist – great album")
        self.assertEqual(musicbox.fallback_title("https://bandcamp.com/track/my-cool-song"),
                         "Bandcamp · my cool song")
        self.assertEqual(musicbox.fallback_title("https://www.bandcamp.com/track/my-cool-song"),
                         "Bandcamp · my cool song")

    def test_bandcamp_thumbnail_host(self):
        self.assertIn("bcbits.com", musicbox.IMAGE_HOSTS)
        self.assertTrue(musicbox.valid_thumbnail("https://f4.bcbits.com/img/a1_5.jpg"))
        self.assertTrue(musicbox.valid_thumbnail("https://bcbits.com/img/a1_5.jpg"))
        for url in (
            "https://evil-bcbits.com/img/a1_5.jpg",
            "https://bcbits.com.evil.test/img/a1_5.jpg",
            "http://f4.bcbits.com/img/a1_5.jpg",
        ):
            with self.subTest(url=url):
                self.assertFalse(musicbox.valid_thumbnail(url))

    def test_bandcamp_results_parsing_dedupe_and_limits(self):
        self.assertEqual(musicbox.Search.bandcamp_results(BANDCAMP_SEARCH_HTML), BANDCAMP_SEARCH_RESULTS)
        self.assertEqual(musicbox.Search.bandcamp_results(BANDCAMP_SEARCH_HTML, 2), BANDCAMP_SEARCH_RESULTS[:2])
        self.assertEqual(musicbox.Search.bandcamp_results(BANDCAMP_SEARCH_HTML, 1), BANDCAMP_SEARCH_RESULTS[:1])
        with self.assertRaises(ValueError):
            musicbox.Search.bandcamp_results(
                '<html><head><title>Client Challenge</title></head><body><div class="searchresult"></div></body></html>')
        with self.assertRaises(ValueError):
            musicbox.Search.bandcamp_results("<html><body>No results found</body></html>")

    def test_bandcamp_search_uses_http_search_and_cache(self):
        self.assertIn("bandcamp", musicbox.SEARCH_SOURCES)
        search = musicbox.Search()
        opener = _FakeOpener(BANDCAMP_SEARCH_HTML.encode())
        search.opener = opener
        with patch.object(musicbox.subprocess, "run") as run:
            self.assertEqual(search.search("bandcamp", " artist & song "), BANDCAMP_SEARCH_RESULTS)
            self.assertEqual(search.search("bandcamp", "artist & song"), BANDCAMP_SEARCH_RESULTS)
            run.assert_not_called()
        self.assertEqual(len(opener.calls), 1)
        request, timeout = opener.calls[0]
        self.assertEqual(timeout, 10)
        self.assertEqual(request.get_header("User-agent"), "musicbox/1.0")
        parts = urlsplit(request.full_url)
        self.assertEqual((parts.scheme, parts.netloc, parts.path), ("https", "bandcamp.com", "/search"))
        self.assertEqual(parse_qs(parts.query), {"item_type": ["t"], "q": ["artist & song"]})
        with patch.object(musicbox.subprocess, "run") as run:
            self.assertEqual(search.search("bandcamp", "artist & song", 2), BANDCAMP_SEARCH_RESULTS[:2])
            run.assert_not_called()
        self.assertEqual(len(opener.calls), 2)
        self.assertEqual(opener.calls[1][1], 10)

    def test_bandcamp_title_resolver_parses_track_page(self):
        html = b"""<html><head>
<meta property="og:title" content="Song, by Artist">
<meta property="og:image" content="https://f4.bcbits.com/img/a1_5.jpg">
</head><body><iframe src="https://bandcamp.com/EmbeddedPlayer/v=2/track=331836143/"></iframe></body></html>"""
        resolver = musicbox.TitleResolver()
        opener = _FakeOpener(html)
        resolver.opener = opener
        url = "https://artist.bandcamp.com/track/song"
        self.assertIsNone(resolver.title(url))
        resolver.executor.shutdown(wait=True)
        self.assertEqual(resolver.title(url), "Song")
        self.assertEqual(len(opener.calls), 1)
        request, timeout = opener.calls[0]
        self.assertEqual(request.full_url, url)
        self.assertEqual(timeout, 4)

    def test_bandcamp_headers_cookie_file(self):
        default = {"User-Agent": "musicbox/1.0"}
        self.assertEqual(musicbox.bandcamp_headers(None), default)
        with tempfile.TemporaryDirectory() as directory:
            cookie_file = Path(directory) / "bandcamp-cookie.txt"
            self.assertEqual(musicbox.bandcamp_headers(cookie_file), default)
            cookie_file.write_text("challenge=abc; other=xyz\n")
            self.assertEqual(musicbox.bandcamp_headers(cookie_file),
                             {"User-Agent": "musicbox/1.0", "Cookie": "challenge=abc; other=xyz"})
            cookie_file.write_text("challenge=abc\nMozilla/5.0 Firefox/140\n")
            self.assertEqual(musicbox.bandcamp_headers(cookie_file),
                             {"User-Agent": "Mozilla/5.0 Firefox/140", "Cookie": "challenge=abc"})
            for bad in ("no-equals-sign\n", "a=" + "x" * 8200 + "\n", "a=b\tc\n",
                        "a=b\nUA\nthird\n", "x" * 20000):
                cookie_file.write_text(bad)
                self.assertEqual(musicbox.bandcamp_headers(cookie_file), default, repr(bad[:30]))

    def test_bandcamp_cookie_sent_for_search_and_resolver(self):
        with tempfile.TemporaryDirectory() as directory:
            cookie_file = Path(directory) / "bandcamp-cookie.txt"
            cookie_file.write_text("fs_challenge=xyz\nMozilla/5.0 Firefox/140\n")
            search = musicbox.Search(cookie_file)
            opener = _FakeOpener(BANDCAMP_SEARCH_HTML.encode())
            search.opener = opener
            self.assertEqual(search.search("bandcamp", "song"), BANDCAMP_SEARCH_RESULTS)
            request, _timeout = opener.calls[0]
            self.assertEqual(request.get_header("Cookie"), "fs_challenge=xyz")
            self.assertEqual(request.get_header("User-agent"), "Mozilla/5.0 Firefox/140")

            html = b"""<html><head>
<meta property="og:title" content="Song, by Artist">
<meta property="og:image" content="https://f4.bcbits.com/img/a1_5.jpg">
</head><body></body></html>"""
            resolver = musicbox.TitleResolver(cookie_file)
            resolver_opener = _FakeOpener(html)
            resolver.opener = resolver_opener
            url = "https://artist.bandcamp.com/track/song"
            self.assertIsNone(resolver.title(url))
            resolver.executor.shutdown(wait=True)
            self.assertEqual(resolver.title(url), "Song")
            resolver_request, _timeout = resolver_opener.calls[0]
            self.assertEqual(resolver_request.get_header("Cookie"), "fs_challenge=xyz")
            self.assertEqual(resolver_request.get_header("User-agent"), "Mozilla/5.0 Firefox/140")

    def test_bandcamp_results_provider_match(self):
        bandcamp = {"url": "https://artist.bandcamp.com/track/my-song", "title": "BC Song",
                    "uploader": "Artist", "thumbnail": "https://f4.bcbits.com/img/a1_5.jpg", "duration": None}
        soundcloud = {"url": "https://soundcloud.com/artist/track", "title": "SC Song", "uploader": "Artist"}
        youtube = {"url": "https://www.youtube.com/watch?v=abc", "title": "YT Song", "uploader": "Artist"}
        entries = [bandcamp, soundcloud, youtube]
        bc_results = musicbox.Search.results("bandcamp", entries)
        self.assertEqual([result["url"] for result in bc_results],
                         ["https://artist.bandcamp.com/track/my-song"])
        self.assertEqual(bc_results[0]["title"], "BC Song")
        self.assertEqual(bc_results[0]["thumbnail"], "https://f4.bcbits.com/img/a1_5.jpg")
        self.assertEqual([result["url"] for result in musicbox.Search.results("youtube", entries)],
                         ["https://www.youtube.com/watch?v=abc"])
        self.assertEqual([result["url"] for result in musicbox.Search.results("soundcloud", entries)],
                         ["https://soundcloud.com/artist/track"])

    def test_bandcamp_autoplay_searches_bandcamp(self):
        entry = {"id": 6, "filename": "https://artist.bandcamp.com/track/last-song"}
        search = Mock()
        search.search.return_value = [{"title": "Suggested", "url": "https://other.bandcamp.com/track/follow-up?si=xyz"}]
        autoplay = musicbox.Autoplay("unused", threading.Lock(), search)
        autoplay.enabled = True
        autoplay.finished = (6, entry["filename"], "Artist - Last song")
        props = {"playlist": [entry], "idle-active": True, "pause": False}
        with patch.object(autoplay, "player", side_effect=lambda *cmd: props.get(cmd[1])) as player:
            autoplay.continue_after(autoplay.finished)
            search.search.assert_called_once_with("bandcamp", "Artist")
            loads = [cmd.args for cmd in player.call_args_list if cmd.args[0] == "loadfile"]
            self.assertEqual(loads, [("loadfile", "https://other.bandcamp.com/track/follow-up", "append-play")])
            self.assertIsNone(autoplay.finished)


if __name__ == "__main__":
    unittest.main()

