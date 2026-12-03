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

    def test_http_and_mpv_commands(self):
        commands = []

        def fake_mpv(_socket, command):
            commands.append(command)
            return {"pause": False, "idle-active": True, "volume": 70, "playlist-count": 0}.get(command[-1])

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
            with patch.object(musicbox, "mpv_command", fake_mpv):
                headers = {"Content-Type": "application/json", "X-Musicbox": "1"}
                self.assertEqual(post({"action": "stop"}), 403)
                self.assertEqual(post({"action": "play", "url": "https://127.0.0.1/"}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": True}, headers), 400)
                self.assertEqual(post({"action": "volume", "value": 101}, headers), 400)
                self.assertEqual(post({"action": "play", "url": "https://youtu.be/abc"}, headers), 200)
                self.assertEqual(post({"action": "queue", "url": "https://soundcloud.com/a/b"}, headers), 200)
                self.assertEqual(commands[-3:], [["loadfile", "https://youtu.be/abc", "replace"], ["set_property", "pause", False], ["loadfile", "https://soundcloud.com/a/b", "append-play"]])
                with urlopen(base + "/api/status") as response:
                    self.assertTrue(json.load(response)["idle"])
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    unittest.main()
