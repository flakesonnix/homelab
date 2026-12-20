import importlib.util
import json
import sys
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest.mock import Mock, patch
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

spec = importlib.util.spec_from_file_location("musicbox", sys.argv.pop(1))
musicbox = importlib.util.module_from_spec(spec)
spec.loader.exec_module(musicbox)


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
            self.assertNotIn(("youtube", "song 0"), search.cache)
            search.search("youtube", "song 50")
            self.assertEqual(run.call_count, 51)
            search.cache[("youtube", "song 50")] = (0, [])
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
                with urlopen(base + "/api/search?" + urlencode({"source": "soundcloud", "q": "artist & title"})) as response:
                    self.assertEqual(json.load(response), {"items": [{"title": "Song"}]})
                    self.assertEqual(response.headers["Cache-Control"], "no-store")
                    self.assertIn("img-src https://*.ytimg.com https://*.sndcdn.com", response.headers["Content-Security-Policy"])
                    self.assertEqual(response.headers["Referrer-Policy"], "no-referrer")
                search.assert_called_once_with("soundcloud", "artist & title")
                mpv.assert_not_called()
            for error, status in ((ValueError("Bad query"), 400), (RuntimeError("Search unavailable"), 503)):
                with patch.object(musicbox.Search, "search", side_effect=error), self.assertRaises(HTTPError) as response:
                    urlopen(base + "/api/search")
                self.assertEqual(response.exception.code, status)
                response.exception.close()
            with self.assertRaises(HTTPError) as response:
                urlopen(base + "/api/search?a=1&b=2&c=3&d=4&e=5")
            self.assertEqual(response.exception.code, 400)
            response.exception.close()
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
                               "volume", "play-item", "remove-item", "move-up", "move-down", "seek", "restart"):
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


if __name__ == "__main__":
    unittest.main()
