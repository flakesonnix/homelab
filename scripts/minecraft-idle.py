#!/usr/bin/env python3
"""On-demand Minecraft server: wake proxy + idle watcher.

The Paper server (minecraft.service) is stopped while nobody plays, which
frees its RAM/CPU entirely. Two helpers bring it back automatically:

  watch   One-shot (systemd timer, every minute): ask RCON for the player
          count. After --idle-minutes with zero players, stop the server
          and install an nft REDIRECT 25565 -> 25567. If RCON is disabled
          or unreachable the watcher never stops anything (fail-safe).

  proxy   TCP listener on 127.0.0.1:25567 (the redirect target, and the
          SSH tunnel endpoint). On a connection it starts minecraft.service
          if needed, waits until the server accepts on 127.0.0.1:25565,
          drops the redirect, then splices bytes in both directions.
          Players connecting while the server starts wait in the proxy
          instead of getting "connection refused".

Bedrock/Geyser (UDP 19132) is not proxied: while the server is stopped,
Bedrock clients cannot wake it; a Java join (or manual start) is needed.
"""

import argparse
import asyncio
import re
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path

JAVA_PORT = 25565
PROXY_PORT = 25567


def log(message):
    print(f"minecraft-idle: {message}", file=sys.stderr, flush=True)


def run(command):
    """Run a command, return its exit code. Never raises."""
    log("run: " + " ".join(command))
    try:
        return subprocess.run(command, check=False).returncode
    except OSError as error:
        log(f"failed to run {command[0]}: {error}")
        return 1


class NftRedirect:
    """Owns the ip mc-idle table: nat prerouting 25565 -> proxy port."""

    def __init__(self, nft, proxy_port):
        self.nft = nft
        self.proxy_port = proxy_port

    def on(self):
        # Start from a clean table: `add rule` appends a duplicate on
        # every call (the watch loop calls on() every minute while the
        # server is stopped), accumulating rules indefinitely.
        run([self.nft, "delete", "table", "ip", "mc-idle"])
        commands = [
            [self.nft, "add", "table", "ip", "mc-idle"],
            [
                self.nft,
                "add",
                "chain",
                "ip",
                "mc-idle",
                "prerouting",
                "{ type nat hook prerouting priority -100; policy accept; }",
            ],
            [
                self.nft,
                "add",
                "rule",
                "ip",
                "mc-idle",
                "prerouting",
                "tcp",
                "dport",
                str(JAVA_PORT),
                "redirect",
                "to",
                f":{self.proxy_port}",
            ],
        ]
        for command in commands:
            # Re-adding existing table/chain/rule exits non-zero; harmless.
            run(command)

    def off(self):
        run([self.nft, "delete", "table", "ip", "mc-idle"])


def service_active(systemctl, unit):
    try:
        result = subprocess.run(
            [systemctl, "is-active", "--quiet", unit], check=False
        )
        return result.returncode == 0
    except OSError:
        return False


def parse_properties(path):
    """Parse a server.properties file into a dict (last value wins)."""
    properties = {}
    for line in Path(path).read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        properties[key.strip()] = value.strip()
    return properties


def rcon_packet(packet_id, packet_type, payload):
    body = struct.pack("<ii", packet_id, packet_type) + payload.encode() + b"\x00\x00"
    return struct.pack("<i", len(body)) + body


def read_exactly(sock, count):
    data = b""
    while len(data) < count:
        chunk = sock.recv(count - len(data))
        if not chunk:
            raise ConnectionError("connection closed")
        data += chunk
    return data


def read_rcon_packet(sock):
    (size,) = struct.unpack("<i", read_exactly(sock, 4))
    body = read_exactly(sock, size)
    packet_id, packet_type = struct.unpack("<ii", body[:8])
    return packet_id, packet_type, body[8:-2].decode(errors="replace")


def rcon_execute(host, port, password, command, timeout=10):
    """Run one RCON command; return the concatenated response text or None."""
    try:
        with socket.create_connection((host, port), timeout=timeout) as sock:
            sock.settimeout(timeout)
            sock.sendall(rcon_packet(1, 3, password))
            packet_id, _, _ = read_rcon_packet(sock)
            if packet_id == -1:
                log("RCON auth failed")
                return None
            sock.sendall(rcon_packet(2, 2, command))
            # Responses end with an empty type-0 terminator packet; a
            # timeout or a closed connection ends them just as well.
            sock.settimeout(3)
            texts = []
            while True:
                try:
                    _, packet_type, text = read_rcon_packet(sock)
                except (OSError, ConnectionError):
                    break
                texts.append(text)
                if packet_type == 0 and not text:
                    break
            return "".join(texts) if texts else None
    except (OSError, ConnectionError, struct.error) as error:
        log(f"RCON unreachable: {error}")
        return None


PLAYER_COUNT = re.compile(r"There are (\d+) of a max of (\d+) players online")


def player_count(response):
    match = PLAYER_COUNT.search(response or "")
    return int(match.group(1)) if match else None


def watch(args):
    redirect = NftRedirect(args.nft, args.proxy_port)
    state = Path(args.state_file)
    if not service_active(args.systemctl, "minecraft.service"):
        # Server deliberately stopped (or not started yet): route joins
        # to the proxy so the next player wakes it.
        redirect.on()
        state.unlink(missing_ok=True)
        return 0
    try:
        properties = parse_properties(args.properties)
    except OSError as error:
        log(f"cannot read {args.properties}: {error}")
        return 0
    password = properties.get("rcon.password", "")
    if properties.get("rcon.enabled", "").lower() != "true" or not password:
        log("RCON disabled or password empty in server.properties; idle-stop inactive")
        return 0
    try:
        port = int(properties.get("rcon.port", "25575"))
    except ValueError:
        log(f"invalid rcon.port in {args.properties!r}; idle-stop inactive")
        return 0
    response = rcon_execute("127.0.0.1", port, password, "list")
    count = player_count(response)
    if count is None:
        log(f"could not parse RCON list response: {response!r}")
        return 0
    if count > 0:
        state.unlink(missing_ok=True)
        return 0
    now = time.time()
    try:
        empty_since = float(state.read_text())
    except (OSError, ValueError):
        state.parent.mkdir(parents=True, exist_ok=True)
        state.write_text(str(now))
        log(f"no players online; idle timer started ({args.idle_minutes} min)")
        return 0
    if now - empty_since < args.idle_minutes * 60:
        log(f"no players online for {int(now - empty_since)}s; waiting")
        return 0
    log(f"no players online for over {args.idle_minutes} min; stopping server")
    if run([args.systemctl, "stop", "minecraft.service"]) == 0:
        redirect.on()
        state.unlink(missing_ok=True)
    return 0


async def wait_for_port(port, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            reader, writer = await asyncio.open_connection("127.0.0.1", port)
            writer.close()
            return True
        except OSError:
            await asyncio.sleep(0.5)
    return False


async def pump(reader, writer):
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        try:
            writer.write_eof()
        except (OSError, RuntimeError):
            pass


async def proxy(args):
    redirect = NftRedirect(args.nft, args.proxy_port)
    lock = asyncio.Lock()

    async def ensure_server():
        if await wait_for_port(JAVA_PORT, 0.2):
            return True
        async with lock:
            if await wait_for_port(JAVA_PORT, 0.2):
                return True
            log("waking minecraft.service")
            proc = await asyncio.create_subprocess_exec(
                args.systemctl, "start", "minecraft.service"
            )
            await proc.wait()
            if await wait_for_port(JAVA_PORT, args.startup_timeout):
                redirect.off()
                log("minecraft.service is up; redirect removed")
                return True
            log("minecraft.service did not accept connections in time")
            return False

    async def handle(reader, writer):
        peer = writer.get_extra_info("peername")
        upstream_writer = None
        try:
            ok = await ensure_server()
            if ok:
                upstream_reader, upstream_writer = await asyncio.open_connection(
                    "127.0.0.1", JAVA_PORT
                )
        except OSError as error:
            log(f"cannot reach minecraft: {error}")
            ok = False
        if upstream_writer is None:
            # Wake failed: close the client socket instead of leaving
            # the player hanging on a dead connection.
            writer.close()
            return
        log(f"proxied connection from {peer}")
        try:
            await asyncio.gather(
                pump(reader, upstream_writer),
                pump(upstream_reader, writer),
                return_exceptions=True,
            )
        finally:
            upstream_writer.close()
            writer.close()

    if not service_active(args.systemctl, "minecraft.service"):
        redirect.on()
    server = await asyncio.start_server(handle, args.listen, args.proxy_port)
    log(f"listening on {args.listen}:{args.proxy_port}")
    async with server:
        await server.serve_forever()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--systemctl", default="systemctl")
    parser.add_argument("--nft", default="nft")
    parser.add_argument("--proxy-port", type=int, default=PROXY_PORT)
    mode = parser.add_subparsers(dest="mode", required=True)
    watch_parser = mode.add_parser("watch")
    watch_parser.add_argument("--properties", required=True)
    watch_parser.add_argument("--state-file", required=True)
    watch_parser.add_argument("--idle-minutes", type=int, default=10)
    proxy_parser = mode.add_parser("proxy")
    proxy_parser.add_argument("--listen", default="127.0.0.1")
    proxy_parser.add_argument("--startup-timeout", type=int, default=180)
    redirect_parser = mode.add_parser("redirect")
    redirect_parser.add_argument("state", choices=["on", "off"])
    args = parser.parse_args()
    if args.mode == "watch":
        return watch(args)
    if args.mode == "redirect":
        redirect = NftRedirect(args.nft, args.proxy_port)
        redirect.on() if args.state == "on" else redirect.off()
        return 0
    try:
        asyncio.run(proxy(args))
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main())
