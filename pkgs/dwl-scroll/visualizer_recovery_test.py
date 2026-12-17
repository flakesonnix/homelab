"""Exercise capture failures with fake processes; never access the user's audio."""
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time


def run(daemon_binary, config_path):
    with tempfile.TemporaryDirectory(prefix="dwl-visualizer-recovery-") as directory:
        root = Path(directory)
        binaries = root / "bin"
        binaries.mkdir()
        mode = root / "mode"
        config = root / "config.toml"
        processes = []

        def executable(name, body):
            path = binaries / name
            path.write_text(f"#!{sys.executable}\n" + body)
            path.chmod(0o755)
            return path

        capture = executable("cava", """import os
from pathlib import Path
import struct
import sys
import time
root = Path(os.environ["HOME"])
name = Path(sys.argv[0]).name
if (root / "mode").read_text() == "unavailable" or (
    name == "cava" and (root / "fail-cava").exists()
):
    sys.exit(1)
(root / (name + ".pid")).write_text(str(os.getpid()))
while True:
    mode = (root / "mode").read_text()
    if mode == "exit":
        sys.exit(0)
    if mode == "idle":
        time.sleep(0.03)
        continue
    active = mode == "active"
    if name == "cava":
        sys.stdout.write(("500;" if active else "0;") * 64 + "\\n")
        sys.stdout.flush()
    else:
        sys.stdout.buffer.write(struct.pack("<ff", *([0.5 if active else 0.0] * 2)) * 2048)
        sys.stdout.buffer.flush()
    time.sleep(0.03)
""")
        (binaries / "pw-cat").symlink_to(capture)
        overlay = executable("overlay", """import os
from pathlib import Path
import time
Path(os.environ["HOME"], "overlay.pid").write_text(str(os.getpid()))
while True:
    time.sleep(1)
""")
        config_text = re.sub(
            r"(?m)^overlay_command = .*$", f'overlay_command = "{overlay}"',
            Path(config_path).read_text(),
        ).replace("[daemon]", "[daemon]\nnotify_on_error = false")
        config.write_text(config_text)
        # No inherited session, D-Bus, Wayland, or PipeWire endpoints. The fake
        # overlay only needs a display variable to pass Kwybars' launch guard.
        env = dict(
            HOME=str(root), PATH=str(binaries), TMPDIR=str(root),
            XDG_RUNTIME_DIR=str(root), XDG_CONFIG_HOME=str(root / "config"),
            XDG_STATE_HOME=str(root / "state"), WAYLAND_DISPLAY="wayland-test",
            KWYBARS_DISABLE_NOTIFICATIONS="1",
        )

        def spawn():
            for path in root.glob("*.pid"):
                path.unlink()
            log = root / f"daemon-{len(processes)}.log"
            with log.open("w") as output:
                process = subprocess.Popen(
                    [daemon_binary, "--config", str(config)], env=env,
                    stdout=output, stderr=output, start_new_session=True,
                )
            processes.append((process, log))
            return process

        def until(predicate, description, process):
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                assert process.poll() is None, "daemon exited: " + description
                if value := predicate():
                    return value
                time.sleep(0.03)
            raise AssertionError("timed out: " + description)

        def pid(name, process):
            path = root / f"{name}.pid"
            return until(lambda: path.read_text() if path.exists() else None,
                         name + " started", process)

        def failed(process):
            assert process.wait(timeout=8) != 0, "capture failure must trigger Restart=on-failure"
            log = next(log for child, log in processes if child is process)
            assert "audio capture stopped" in log.read_text(), log.read_text()

        try:
            mode.write_text("silence")
            process = spawn()
            cava_pid = int(pid("cava", process))
            # Longer than the silence timeout: a healthy silent capture must
            # stay alive, without starting an overlay or requesting a restart.
            time.sleep(2.5)
            assert process.poll() is None
            assert int(pid("cava", process)) == cava_pid
            assert not (root / "overlay.pid").exists()
            # A live capture may pause frame delivery during silence, too.
            mode.write_text("idle")
            time.sleep(2.5)
            assert process.poll() is None
            assert not (root / "overlay.pid").exists()
            os.kill(cava_pid, signal.SIGKILL)
            failed(process)

            # A service restart gets a new capture and can render again.
            mode.write_text("active")
            process = spawn()
            assert int(pid("cava", process)) != cava_pid
            overlay_pid = int(pid("overlay", process))
            mode.write_text("exit")  # Even a clean capture EOF is a failure.
            failed(process)
            assert not Path(f"/proc/{overlay_pid}").exists(), "overlay was not reaped"

            # No capture backend available at startup must not silently turn
            # into dummy animation and prevent systemd from trying again.
            mode.write_text("unavailable")
            process = spawn()
            failed(process)
            assert not (root / "overlay.pid").exists()

            # Recovery also covers Kwybars' pw-cat fallback, not just CAVA.
            mode.write_text("silence")
            (root / "fail-cava").touch()
            process = spawn()
            pw_pid = int(pid("pw-cat", process))
            until(lambda: "audio source: Pipewire" in processes[-1][1].read_text(),
                  "PipeWire fallback selected", process)
            os.kill(pw_pid, signal.SIGKILL)
            failed(process)

            (root / "fail-cava").unlink()
            mode.write_text("active")
            process = spawn()
            pid("cava", process)
            pid("overlay", process)
            assert process.poll() is None

            # Deliberately selecting the dummy backend remains supported.
            os.killpg(process.pid, signal.SIGTERM)
            process.wait(timeout=5)
            config.write_text(config_text.replace('backend = "cava"', 'backend = "dummy"'))
            mode.write_text("unavailable")
            process = spawn()
            pid("overlay", process)
            assert process.poll() is None
            print("visualizer recovery: silence, crash, EOF, startup outage, fallback and recovery OK")
        except Exception:
            for _, log in processes:
                print(f"{log.name}:\n{log.read_text()}", file=sys.stderr)
            raise
        finally:
            for process, _ in reversed(processes):
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait(timeout=5)


if __name__ == "__main__":
    run(*sys.argv[1:])
