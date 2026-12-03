import importlib.util
import json
import sys
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest.mock import patch
from urllib.error import HTTPError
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
                return error.code

        try:
            with patch.object(musicbox, "mpv_command", fake_mpv), patch.object(musicbox.TitleResolver, "title", return_value=None):
                headers = {"Content-Type": "application/json", "X-Musicbox": "1"}
                self.assertEqual(post({"action": "stop"}), 403)
                self.assertEqual(post({"action": "play", "url": "https://127.0.0.1/"}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": True}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": 101}, headers), 400)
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
