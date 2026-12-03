import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest import mock
import urllib.error

script = Path(os.environ.get("LIBRENMS_RECONCILE_SCRIPT", Path(__file__).parent.parent / "scripts/librenms-reconcile.py"))
spec = importlib.util.spec_from_file_location("librenms_reconcile", script)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class FakeAPI:
    def __init__(self, devices):
        self.devices = devices
        self.created = []

    def devices_when_ready(self):
        return self.devices

    def request(self, data=None):
        self.created.append(data)


class ReconcileTests(unittest.TestCase):
    def test_creates_ping_only_devices_and_skips_existing_ip(self):
        api = FakeAPI([{"hostname": "router.example", "ip": "10.8.0.1"}])
        devices = [
            {"hostname": "10.8.0.1", "display_template": "mireo"},
            {"hostname": "10.8.0.15", "display_template": "management"},
            {"hostname": "10.8.0.15", "display_template": "duplicate"},
        ]
        self.assertEqual(sync.reconcile(api, devices), 1)
        self.assertEqual(api.created, [{
            "hostname": "10.8.0.15", "display_template": "management",
            "snmp_disable": True, "force_add": True,
        }])

    def test_existing_snmp_devices_are_not_changed(self):
        api = FakeAPI([{"hostname": "10.8.0.15", "snmp_disable": 0}])
        self.assertEqual(sync.reconcile(api, [{"hostname": "10.8.0.15", "display_template": "management"}]), 0)
        self.assertEqual(api.created, [])

    def test_invalid_address_fails(self):
        api = FakeAPI([])
        with self.assertRaises(ValueError):
            sync.reconcile(api, [{"hostname": "not-an-address", "display_template": "host"}])
        self.assertEqual(api.created, [])

    def test_retry_temporary_failure_not_unauthorized(self):
        api = sync.LibreNMS("http://localhost", "librenms.home.arpa", "test-token")
        busy = urllib.error.HTTPError(api.url, 502, "not ready", {}, None)
        unauthorized = urllib.error.HTTPError(api.url, 401, "unauthorized", {}, None)
        with mock.patch.object(api, "request", side_effect=[busy, {"devices": []}]) as request:
            with mock.patch.object(sync.time, "sleep"):
                self.assertEqual(api.devices_when_ready(), [])
            self.assertEqual(request.call_count, 2)
        with mock.patch.object(api, "request", side_effect=unauthorized) as request:
            with self.assertRaises(urllib.error.HTTPError):
                api.devices_when_ready()
            self.assertEqual(request.call_count, 1)

    def test_end_to_end_and_idempotence(self):
        devices = []
        seen = []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append((self.command, self.headers.get("X-Auth-Token"), self.headers.get("Host")))
                self.respond({"status": "ok", "devices": devices})

            def do_POST(self):
                seen.append((self.command, self.headers.get("X-Auth-Token"), self.headers.get("Host")))
                item = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                devices.append(item)
                self.respond({"status": "ok", "devices": [item]})

            def respond(self, obj):
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(obj).encode())

            def log_message(self, *args):
                pass

        with HTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as temp:
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                root = Path(temp)
                (root / "devices").write_text(json.dumps([
                    {"hostname": "10.8.0.1", "display_template": "mireo"},
                    {"hostname": "10.8.0.15", "display_template": "management"},
                ]))
                (root / "token").write_text("test-token")
                command = [sys.executable, str(script), "--devices", str(root / "devices"),
                           "--token-file", str(root / "token"), "--host", "librenms.home.arpa",
                           "--url", f"http://127.0.0.1:{server.server_port}"]
                subprocess.run(command, check=True, capture_output=True)
                subprocess.run(command, check=True, capture_output=True)
            finally:
                server.shutdown()
                thread.join()
        self.assertEqual(len(devices), 2)
        self.assertTrue(all(item["snmp_disable"] and item["force_add"] for item in devices))
        self.assertEqual([item[0] for item in seen], ["GET", "POST", "POST", "GET"])
        self.assertTrue(all(item[1:] == ("test-token", "librenms.home.arpa") for item in seen))


if __name__ == "__main__":
    unittest.main()
