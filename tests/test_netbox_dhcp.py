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

script = Path(os.environ.get("NETBOX_DHCP_SCRIPT", Path(__file__).parent.parent / "scripts/netbox-dhcp-sync.py"))
spec = importlib.util.spec_from_file_location("netbox_dhcp", script)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class FakeAPI:
    def __init__(self, records=()):
        self.records = records
        self.calls = []

    def addresses(self):
        return iter(self.records)

    def request(self, path, method="GET", data=None):
        self.calls.append((path, method, data))


def record(number, address, description="manual", status="active", vrf=None):
    return {
        "id": number,
        "address": address,
        "description": description,
        "dns_name": "",
        "status": {"value": status},
        "vrf": vrf,
    }


class LeaseTests(unittest.TestCase):
    def test_parse_ipv4_ipv6_and_expiry(self):
        leases = sync.parse_leases(
            "duid 00:01\n"
            "2000 aa:bb:cc:dd:ee:ff 10.8.0.123 laptop *\n"
            "0 1234 fd00:cafe:1::123 phone *\n"
            "999 11:22:33:44:55:66 10.8.0.124 old *\n"
            "2000 0 192.0.2.1 outside *\n",
            1000,
        )
        self.assertEqual(set(leases), {"10.8.0.123", "fd00:cafe:1::123"})
        self.assertEqual(leases["10.8.0.123"]["address"], "10.8.0.123/24")
        self.assertEqual(leases["10.8.0.123"]["dns_name"], "laptop.home.arpa")
        self.assertEqual(leases["fd00:cafe:1::123"]["address"], "fd00:cafe:1::123/64")
        self.assertIn("expires never", leases["fd00:cafe:1::123"]["description"])

    def test_untrusted_or_absent_hostname(self):
        for value in ("*", "bad/name", "-bad", "other.example", "x\"x"):
            self.assertEqual(sync.dns_name(value), "")
        self.assertEqual(sync.dns_name("Phone.Home.Arpa."), "phone.home.arpa")

    def test_vm_hostname_does_not_claim_a_conflicting_web_alias(self):
        dns = sync.static_dns(["librenms.home.arpa,librenms,10.8.0.1,fd00:cafe:1::1"])
        leases = sync.parse_leases("2000 aa 10.8.0.15 librenms *\n", 1000, dns)
        self.assertEqual(leases["10.8.0.15"]["dns_name"], "")
        self.assertIn("hostname librenms.home.arpa", leases["10.8.0.15"]["description"])

    def test_invalid_or_duplicate_file_fails_before_updates(self):
        for text in ("bad line\n", "nope client 10.8.0.1 host *", "2000 c 10.8.0.1 a *\n2000 d 10.8.0.1 b *"):
            with self.assertRaises(ValueError):
                sync.parse_leases(text, 1000)

    def test_creates_only_new_nonstatic_ips_and_preserves_manual(self):
        leases = sync.parse_leases(
            "2000 aa 10.8.0.101 a *\n2000 bb 10.8.0.102 b *\n"
            "2000 cc 10.8.0.103 c *\n2000 dd 10.8.0.104 d *\n", 1000
        )
        api = FakeAPI([record(1, "10.8.0.102/24"), record(2, "10.8.0.104/24", vrf={"id": 1})])
        sync.reconcile(api, leases, {"10.8.0.103"})
        self.assertEqual([call[2]["address"] for call in api.calls], ["10.8.0.101/24", "10.8.0.104/24"])
        self.assertTrue(all(call[1] == "POST" for call in api.calls))

    def test_deprecates_only_owned_and_restores_renewed(self):
        leases = sync.parse_leases("2000 aa 10.8.0.101 laptop *\n", 1000)
        api = FakeAPI([
            record(1, "10.8.0.101/24", sync.MARKER + "old", "deprecated"),
            record(2, "10.8.0.102/24", sync.MARKER + "old", "dhcp"),
            record(3, "10.8.0.103/24", "manual", "dhcp"),
            record(4, "10.8.0.104/24", sync.MARKER + "old", "deprecated"),
        ])
        sync.reconcile(api, leases, set())
        self.assertEqual(len(api.calls), 2)
        self.assertEqual(api.calls[0][0:2], ("/api/ipam/ip-addresses/1/", "PATCH"))
        self.assertEqual(api.calls[0][2]["status"], "dhcp")
        self.assertEqual(api.calls[1], ("/api/ipam/ip-addresses/2/", "PATCH", {"status": "deprecated"}))

    def test_device_changes_ip(self):
        old = sync.parse_leases("2000 aa:bb:cc:dd:ee:ff 10.8.0.101 laptop *\n", 1000)
        existing = record(1, old["10.8.0.101"]["address"], old["10.8.0.101"]["description"], "dhcp")
        existing["dns_name"] = old["10.8.0.101"]["dns_name"]
        new = sync.parse_leases("3000 aa:bb:cc:dd:ee:ff 10.8.0.110 laptop *\n", 1000)
        api = FakeAPI([existing])
        sync.reconcile(api, new, set())
        self.assertEqual(api.calls[0][2]["address"], "10.8.0.110/24")
        self.assertEqual(api.calls[1], ("/api/ipam/ip-addresses/1/", "PATCH", {"status": "deprecated"}))

    def test_unchanged_owned_lease_does_not_write(self):
        leases = sync.parse_leases("2000 aa 10.8.0.101 laptop *\n", 1000)
        item = record(1, "10.8.0.101/24", leases["10.8.0.101"]["description"], "dhcp")
        item["dns_name"] = "laptop.home.arpa"
        api = FakeAPI([item])
        sync.reconcile(api, leases, set())
        self.assertEqual(api.calls, [])

    def test_api_pagination_and_bearer_header(self):
        seen = []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append((self.path, self.headers.get("Authorization"), self.headers.get("Host")))
                page = {"results": [record(len(seen), "10.8.0.1/24")], "next": "next" if len(seen) == 1 else None}
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(page).encode())

            def log_message(self, *args):
                pass

        with HTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                api = sync.NetBox(f"http://127.0.0.1:{server.server_port}", "netbox.home.arpa", "test-token")
                self.assertEqual(len(list(api.addresses())), 2)
            finally:
                server.shutdown()
                thread.join()
        self.assertEqual(seen[0][1:], ("Bearer test-token", "netbox.home.arpa"))
        self.assertIn("offset=1", seen[1][0])

    def test_end_to_end_new_then_expired_lease(self):
        records = []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.respond({"results": records, "next": None})

            def do_POST(self):
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                data.update(id=1, vrf=None, status={"value": data["status"]})
                records.append(data)
                self.respond(data)

            def do_PATCH(self):
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                records[0]["status"] = {"value": data["status"]}
                self.respond(records[0])

            def respond(self, data):
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(data).encode())

            def log_message(self, *args):
                pass

        with HTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as temp:
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                root = Path(temp)
                (root / "leases").write_text("0 aa 10.8.0.101 laptop *\n")
                (root / "static").write_text("[]")
                (root / "dns").write_text("[]")
                (root / "token").write_text("test-token")
                command = [sys.executable, str(script), "--lease-file", str(root / "leases"),
                           "--static-file", str(root / "static"), "--dns-file", str(root / "dns"),
                           "--token-file", str(root / "token"),
                           "--url", f"http://127.0.0.1:{server.server_port}", "--host", "netbox.home.arpa"]
                subprocess.run(command, check=True, capture_output=True)
                self.assertEqual(records[0]["status"]["value"], "dhcp")
                (root / "leases").write_text("")
                subprocess.run(command, check=True, capture_output=True)
                self.assertEqual(records[0]["status"]["value"], "deprecated")
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    unittest.main()
