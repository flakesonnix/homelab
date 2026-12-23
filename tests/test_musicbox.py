import importlib.util
import json
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

spec = importlib.util.spec_from_file_location("musicbox", sys.argv.pop(1))
musicbox = importlib.util.module_from_spec(spec)
spec.loader.exec_module(musicbox)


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
        ):
            with self.subTest(url=url):
                self.assertTrue(musicbox.valid_url(url))

    def test_disallowed_urls(self):
        for url in (
            "http://youtube.com/watch?v=abc", "https://youtube.com.evil.test/watch?v=abc",
            "https://youtube.com@127.0.0.1/watch", "https://youtube.com:8080/watch?v=abc",
            "https://youtube.com/redirect?q=http://127.0.0.1/", "file:///etc/passwd",
            "https://soundcloud.com/artist/track\nfoo", "https://soundcloud.com/", None,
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

    def test_eq_defaults_parse_and_drift_guard(self):
        self.assertEqual(musicbox.parse_eq_defaults("bass=3,mids=-1.5,presence=1.5"), musicbox.EQ_DEFAULTS)
        for spec in ("bass=3", "bass=x,mids=0,presence=0", "bass=99,mids=0,presence=0", ""):
            with self.subTest(spec=spec), self.assertRaises(ValueError):
                musicbox.parse_eq_defaults(spec)
        self.assertEqual(
            musicbox.eq_lavfi(musicbox.EQ_DEFAULTS),
            "@meter:lavfi=[lowshelf=f=70:w=1:g=3,equalizer=f=250:t=q:w=1.2:g=-1.5,"
            "equalizer=f=3000:t=q:w=1.2:g=1.5,astats=metadata=1:reset=1]",
        )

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
                self.assertEqual(state["eq"], {"bass": 3, "mids": -1.5, "presence": 1.5})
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
                properties["af-metadata/meter"] = {}
                self.assertIsNone(status()["meter"])
                properties["af-metadata/meter"] = {"lavfi.astats.1.Peak_level": "nan"}
                self.assertIsNone(status()["meter"])
                # A valid eq rebuilds the whole @meter graph and is echoed in status.
                self.assertEqual(post({"action": "eq", "value": {"bass": 6, "mids": 0, "presence": -3}}), 200)
                self.assertEqual(commands[-1], ["set_property", "af",
                    "@meter:lavfi=[lowshelf=f=70:w=1:g=6,equalizer=f=250:t=q:w=1.2:g=0,"
                    "equalizer=f=3000:t=q:w=1.2:g=-3,astats=metadata=1:reset=1]"])
                self.assertEqual(status()["eq"], {"bass": 6, "mids": 0, "presence": -3})
                for bad in (
                    {"bass": 1, "mids": 0}, {"bass": 1, "mids": 0, "presence": 0, "extra": 0},
                    {"bass": True, "mids": 0, "presence": 0}, {"bass": 13, "mids": 0, "presence": 0},
                    {"bass": 0.3, "mids": 0, "presence": 0}, {"bass": "3", "mids": 0, "presence": 0},
                    {"bass": float("nan"), "mids": 0, "presence": 0}, [6, 0, -3], None, 50,
                ):
                    before = list(commands)
                    self.assertEqual(post({"action": "eq", "value": bad}), 400, repr(bad))
                    self.assertEqual(commands, before, "invalid eq must not reach the player: " + repr(bad))
                self.assertEqual(status()["eq"], {"bass": 6, "mids": 0, "presence": -3})
                # Guests get 403 before validation even runs.
                before = list(commands)
                self.assertEqual(post({"action": "eq", "value": {"bass": "bad"}}, guest=True), 403)
                self.assertEqual(commands, before)
                # A player restart reloads the Nix defaults; status must follow.
                with patch.object(musicbox.subprocess, "run") as restart:
                    self.assertEqual(post({"action": "restart"}), 200)
                    restart.assert_called_once()
                self.assertEqual(status()["eq"], {"bass": 3, "mids": -1.5, "presence": 1.5})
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

    def test_status_video_and_server_time_track_current_item(self):
        player = FakePlayer()
        server = ThreadingHTTPServer(("127.0.0.1", 0), musicbox.make_handler("unused", b"musicbox"))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"

        def status():
            with urlopen(base + "/api/status") as response:
                return json.load(response)

        none_video = {"source": None, "video_id": None, "url": None, "thumbnail": None}
        cases = (
            ("youtube current",
             [{"id": 1, "filename": "https://youtu.be/abc123", "current": True}],
             {"source": "youtube", "video_id": "abc123",
              "url": "https://www.youtube.com/watch?v=abc123",
              "thumbnail": "https://i.ytimg.com/vi/abc123/hqdefault.jpg"}),
            ("soundcloud current",
             [{"id": 1, "filename": "https://soundcloud.com/artist/track", "current": True}],
             {"source": "soundcloud", "video_id": None,
              "url": "https://soundcloud.com/artist/track", "thumbnail": None}),
            ("empty playlist / idle", [], none_video),
            ("no current item / idle",
             [{"id": 1, "filename": "https://youtu.be/abc123"}], none_video),
        )
        try:
            with patch.object(musicbox, "mpv_command", player), patch.object(musicbox.TitleResolver, "title", return_value=None):
                for name, playlist, expected in cases:
                    with self.subTest(name=name):
                        player.playlist = playlist
                        state = status()
                        self.assertIsInstance(state["server_time"], float)
                        self.assertGreater(state["server_time"], 0)
                        self.assertEqual(state["video"], expected)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_video_info_helper(self):
        if not hasattr(musicbox, "video_info"):
            self.skipTest("musicbox.video_info is not available")
        none_video = {"source": None, "video_id": None, "url": None, "thumbnail": None}
        youtube = {"source": "youtube", "video_id": "abc123",
                   "url": "https://www.youtube.com/watch?v=abc123",
                   "thumbnail": "https://i.ytimg.com/vi/abc123/hqdefault.jpg"}
        soundcloud = {"source": "soundcloud", "video_id": None,
                      "url": "https://soundcloud.com/artist/track", "thumbnail": None}
        for url, expected in (
            ("https://www.youtube.com/watch?v=abc123", youtube),
            ("https://www.youtube.com/watch?v=abc123&list=PLabc&si=xyz", youtube),
            ("https://youtu.be/abc123?si=xyz", youtube),
            ("https://www.youtube.com/shorts/abc123", youtube),
            ("https://soundcloud.com/artist/track", soundcloud),
            ("https://soundcloud.com/artist/track?si=xyz", soundcloud),
        ):
            with self.subTest(url=url):
                self.assertEqual(musicbox.video_info(url), expected)
        for url in (
            "https://www.youtube.com/playlist?list=PLabc",
            "https://soundcloud.com/artist/sets/songs",
            "https://example.com/track", "not-a-url", "file:///etc/passwd", "",
        ):
            with self.subTest(url=url):
                info = musicbox.video_info(url)
                self.assertEqual(none_video if info is None else info, none_video)


if __name__ == "__main__":
    unittest.main()
