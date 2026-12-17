"""Render on isolated headless outputs; never connect to the user's audio/session."""
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time
import tomllib

from PIL import Image, ImageChops


def run(compositor_binary, overlay_binary, config_path):
    config_text = Path(config_path).read_text()
    config = tomllib.loads(config_text)
    assert config["overlay"]["layer"] == "bottom"
    assert config["overlay"]["monitor_mode"] == "all"
    assert config["visualizer"]["backend"] == "cava"
    assert config["visualizer"]["framerate"] == 30
    assert config["visualizer"]["color_rgba"] == "rgba(198, 155, 255, 0.65)"
    assert config["visualizer"]["color2_rgba"] == "rgba(243, 139, 168, 0.65)"
    assert config["daemon"]["stop_on_silence"]
    assert Path(config["daemon"]["overlay_command"]).is_file()

    with tempfile.TemporaryDirectory(prefix="dwl-visualizer-") as directory:
        root = Path(directory)
        env = os.environ.copy()
        for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "DBUS_SESSION_BUS_ADDRESS",
                    "KWYBARS_CONFIG", "KWYBARS_FRAME_SOCKET", "KWYBARS_LOG_FILE"):
            env.pop(key, None)
        env.update(
            HOME=str(root),
            XDG_RUNTIME_DIR=str(root),
            XDG_CONFIG_HOME=str(root / "config"),
            XDG_CACHE_HOME=str(root / "cache"),
            XDG_STATE_HOME=str(root / "state"),
            XDG_DATA_HOME=str(root / "data"),
            XDG_CURRENT_DESKTOP="dwl-scroll",
            GDK_BACKEND="wayland",
            GSK_RENDERER="cairo",
            WLR_BACKENDS="headless",
            WLR_HEADLESS_OUTPUTS="2",
            WLR_RENDERER="pixman",
            KWYBARS_DISABLE_NOTIFICATIONS="1",
        )
        processes = []
        logs = []

        def spawn(name, args):
            log = (root / f"{name}.log").open("w")
            logs.append(log)
            process = subprocess.Popen(args, env=env, stdout=log, stderr=log)
            processes.append(process)
            return process

        def until(predicate, description):
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                for process in processes:
                    assert process.poll() is None, f"process exited: {process.args}"
                value = predicate()
                if value:
                    return value
                time.sleep(0.05)
            raise AssertionError("timed out: " + description)

        def command(*args):
            return subprocess.check_output(args, env=env, stderr=subprocess.STDOUT)

        def shot(output):
            path = root / "shot.png"
            command("grim", "-o", output, str(path))
            with Image.open(path) as image:
                return image.convert("RGB")

        def client_bounds(output):
            image = shot(output)
            mask = Image.new("1", image.size)
            mask.putdata([pixel == (170, 0, 0) for pixel in image.get_flattened_data()])
            return mask.getbbox()

        try:
            # No session activation, host D-Bus, PipeWire or real Wayland sockets.
            bus_config = root / "bus.conf"
            bus_config.write_text(f"""<busconfig>
  <type>session</type><listen>unix:path={root}/bus</listen><auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/>
  </policy>
</busconfig>""")
            spawn("bus", ["dbus-daemon", "--nofork", f"--config-file={bus_config}"])
            until(lambda: (root / "bus").is_socket(), "private session bus")
            env["DBUS_SESSION_BUS_ADDRESS"] = f"unix:path={root}/bus"
            spawn("compositor", [compositor_binary])
            socket = until(lambda: next((p for p in root.glob("wayland-*") if p.is_socket()), None),
                           "Wayland socket")
            env["WAYLAND_DISPLAY"] = socket.name
            spawn("wallpaper", ["swaybg", "--color", "#102030"])
            outputs = ("HEADLESS-1", "HEADLESS-2")
            for output in outputs:
                until(lambda: shot(output).getpixel((0, 0)) == (16, 32, 48), "wallpaper")

            typed = root / "typed"
            ready = root / "ready"
            spawn("client", [
                "foot", "--config=/dev/null", "--app-id=dwl-visualizer-test",
                "--override=font=Iosevka:size=10",
                "--override=colors-dark.background=aa0000",
                "--override=colors-light.background=aa0000", "sh", "-c",
                f"touch {shlex.quote(str(ready))}; read -r line; "
                f"printf %s \"$line\" > {shlex.quote(str(typed))}; sleep 120",
            ])
            client_output = until(
                lambda: next((output for output in outputs if client_bounds(output)), None),
                "normal window",
            )
            bounds = client_bounds(client_output)
            until(ready.exists, "keyboard reader")
            baseline = {output: shot(output) for output in outputs}

            # Deterministic built-in frames; no audio capture during tests.
            test_config = root / "visualizer.toml"
            test_config.write_text(config_text.replace('backend = "cava"', 'backend = "dummy"'))
            spawn("overlay", [overlay_binary, "--config", str(test_config)])
            for output in outputs:
                changed = until(lambda: ImageChops.difference(shot(output), baseline[output]).getbbox(),
                                "spectrum on " + output)
                width, height = baseline[output].size
                assert changed[0] >= 24 and changed[2] <= width - 24, changed
                assert changed[1] >= height - 264 and changed[3] <= height - 24, changed
            assert client_bounds(client_output) == bounds, "overlay reserved space or covered the client"
            command("wtype", "spectrum", "-k", "Return")
            until(typed.exists, "keyboard focus retained by client")
            assert typed.read_text() == "spectrum"

            command("wtype", "-M", "logo", "-k", "f", "-m", "logo")
            width, height = baseline[client_output].size
            until(lambda: client_bounds(client_output) == (0, 0, width, height),
                  "fullscreen covers spectrum")
            assert shot(client_output).getpixel((width // 2, height - 48)) == (170, 0, 0)
            print("visualizer: both outputs, transparency, stacking, geometry and keyboard focus OK")
        except Exception:
            for path in root.glob("*.log"):
                print(f"{path.name}:\n{path.read_text()}", file=sys.stderr)
            raise
        finally:
            for process in reversed(processes):
                if process.poll() is None:
                    process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            for log in logs:
                log.close()


if __name__ == "__main__":
    run(*sys.argv[1:])
