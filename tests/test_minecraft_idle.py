import importlib.util
import socket
import struct
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("minecraft_idle", sys.argv.pop(1))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def read_packet(conn):
    size = struct.unpack("<i", conn.recv(4))[0]
    body = b""
    while len(body) < size:
        body += conn.recv(size - len(body))
    packet_id, packet_type = struct.unpack("<ii", body[:8])
    return packet_id, packet_type, body[8:-2].decode()


def send_packet(conn, packet_id, packet_type, payload):
    body = struct.pack("<ii", packet_id, packet_type) + payload.encode() + b"\x00\x00"
    conn.sendall(struct.pack("<i", len(body)) + body)


class FakeRcon(threading.Thread):
    """Minimal Source RCON server: password 'secret', `list` -> self.count players."""

    def __init__(self, count):
        super().__init__(daemon=True)
        self.count = count
        self.sock = socket.socket()
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        self.sock.listen(1)

    def run(self):
        conn, _ = self.sock.accept()
        with conn:
            packet_id, _, payload = read_packet(conn)
            if payload != "secret":
                send_packet(conn, -1, 2, "")
                return
            send_packet(conn, packet_id, 2, "")
            packet_id, _, _ = read_packet(conn)
            send_packet(conn, packet_id, 0, f"There are {self.count} of a max of 20 players online.")
            send_packet(conn, packet_id, 0, "")


class ParseTest(unittest.TestCase):
    def test_player_count(self):
        self.assertEqual(mod.player_count("There are 3 of a max of 20 players online: a, b"), 3)
        self.assertEqual(mod.player_count("There are 0 of a max of 20 players online."), 0)
        self.assertIsNone(mod.player_count("no count here"))
        self.assertIsNone(mod.player_count(None))
        self.assertIsNone(mod.player_count(""))

    def test_parse_properties(self):
        with tempfile.NamedTemporaryFile("w", delete=False) as handle:
            handle.write("# comment\nrcon.enabled=true\nrcon.password = s e c\nempty=\nnovalue\n")
            path = handle.name
        self.assertEqual(
            mod.parse_properties(path),
            {"rcon.enabled": "true", "rcon.password": "s e c", "empty": ""},
        )


class RconTest(unittest.TestCase):
    def test_execute_list(self):
        server = FakeRcon(2)
        server.start()
        response = mod.rcon_execute("127.0.0.1", server.port, "secret", "list")
        self.assertEqual(mod.player_count(response), 2)

    def test_wrong_password(self):
        server = FakeRcon(0)
        server.start()
        self.assertIsNone(mod.rcon_execute("127.0.0.1", server.port, "nope", "list"))

    def test_unreachable(self):
        self.assertIsNone(mod.rcon_execute("127.0.0.1", 1, "secret", "list", timeout=1))


class WatchTest(unittest.TestCase):
    def args(self, properties):
        return mod.argparse.Namespace(
            nft="nft-stub",
            proxy_port=25567,
            systemctl="systemctl-stub",
            properties=str(properties),
            state_file="state",
            idle_minutes=0,
        )

    def write_properties(self, text):
        handle = tempfile.NamedTemporaryFile("w", delete=False)
        handle.write(text)
        handle.close()
        return Path(handle.name)

    def test_rcon_disabled_never_stops(self):
        properties = self.write_properties("rcon.enabled=false\nrcon.password=secret\n")
        with patch.object(mod, "service_active", return_value=True), patch.object(mod, "run") as run:
            self.assertEqual(mod.watch(self.args(properties)), 0)
            run.assert_not_called()

    def test_empty_password_never_stops(self):
        properties = self.write_properties("rcon.enabled=true\nrcon.password=\n")
        with patch.object(mod, "service_active", return_value=True), patch.object(mod, "run") as run:
            self.assertEqual(mod.watch(self.args(properties)), 0)
            run.assert_not_called()

    def test_zero_players_stops_and_redirects(self):
        properties = self.write_properties("rcon.enabled=true\nrcon.password=secret\nrcon.port=25575\n")
        commands = []
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp) / "empty-since"
            state.write_text("1000")
            args = self.args(properties)
            args.state_file = str(state)
            with patch.object(mod, "service_active", return_value=True), \
                    patch.object(mod, "rcon_execute", return_value="There are 0 of a max of 20 players online."), \
                    patch.object(mod, "run", side_effect=lambda cmd: commands.append(cmd) or 0):
                self.assertEqual(mod.watch(args), 0)
            self.assertFalse(state.exists())
        flat = [" ".join(cmd) for cmd in commands]
        self.assertTrue(any("systemctl-stub stop minecraft.service" in cmd for cmd in flat), flat)
        self.assertTrue(any("nft-stub add rule" in cmd for cmd in flat), flat)

    def test_players_online_clears_state(self):
        properties = self.write_properties("rcon.enabled=true\nrcon.password=secret\n")
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp) / "empty-since"
            state.write_text("1000")
            args = self.args(properties)
            args.state_file = str(state)
            with patch.object(mod, "service_active", return_value=True), \
                    patch.object(mod, "rcon_execute", return_value="There are 1 of a max of 20 players online: a"), \
                    patch.object(mod, "run") as run:
                self.assertEqual(mod.watch(args), 0)
                run.assert_not_called()
            self.assertFalse(state.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
