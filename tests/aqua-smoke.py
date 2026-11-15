"""Smoke-test Aqua's real clients without touching the live desktop or user bus."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageChops


def main(desktop):
    share = desktop / "share/aqua"
    with tempfile.TemporaryDirectory(prefix="aqua-") as directory:
        root = Path(directory)
        env = os.environ.copy()
        for key in ("DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "XDG_ACTIVATION_TOKEN"):
            env.pop(key, None)
        env.update(
            HOME=str(root),
            XDG_RUNTIME_DIR=str(root),
            XDG_CONFIG_HOME=str(root / "config"),
            XDG_CACHE_HOME=str(root / "cache"),
            XDG_DATA_HOME=str(root / "data"),
            XDG_DATA_DIRS=env["AQUA_TEST_DATA_DIRS"],
            XDG_CURRENT_DESKTOP="aqua",
            AQUA_CONFIG_DIR=str(share),
            DCONF_PROFILE=str(share / "dconf-profile"),
            GTK_THEME="adw-gtk3-dark",
            GDK_BACKEND="wayland",
            GTK_A11Y="none",
            WLR_BACKENDS="headless",
            WLR_HEADLESS_OUTPUTS="1",
            WLR_RENDERER="pixman",
            LABWC_UPDATE_ACTIVATION_ENV="0",
            NO_AT_BRIDGE="1",
        )
        processes = []
        completed = []

        def start(name, command, input_text=None):
            log = root / f"{name}.log"
            with log.open("w") as output:
                process = subprocess.Popen(command, env=env, stdout=output, stderr=output,
                                           stdin=subprocess.PIPE if input_text is not None else subprocess.DEVNULL)
            processes.append((name, process, log))
            if input_text is not None:
                process.stdin.write(input_text.encode())
                process.stdin.close()
            return process

        def run(command):
            return subprocess.run(command, env=env, check=True, capture_output=True, timeout=10)

        def alive():
            for name, process, log in processes:
                assert process.poll() is None, f"{name} exited: {log.read_text()}"

        try:
            compositor = start("labwc", ["labwc", "-d", "-C", str(share / "labwc")])
            deadline = time.monotonic() + 15
            while not any(p.is_socket() for p in root.glob("wayland-*")):
                alive()
                assert time.monotonic() < deadline, "compositor socket timeout"
                time.sleep(0.05)
            sockets = [p for p in root.glob("wayland-*") if not p.name.endswith(".lock")]
            env["WAYLAND_DISPLAY"] = sockets[0].name
            env["LABWC_PID"] = str(compositor.pid)
            assert b"HEADLESS" in run(["wlr-randr"]).stdout

            start("wallpaper", ["swaybg", "-m", "fill", "-i", str(share / "wallpaper.svg")])
            time.sleep(0.5)
            alive()
            image = root / "wallpaper.png"
            run(["grim", str(image)])
            with Image.open(image) as wallpaper:
                assert len(wallpaper.convert("RGB").getcolors(wallpaper.width * wallpaper.height)) > 100, "wallpaper did not render"

            start("swaync", ["swaync", "-c", str(share / "notifications.json"), "-s", str(share / "notifications.css")])
            deadline = time.monotonic() + 10
            while b"boolean true" not in run([
                "dbus-send", "--session", "--print-reply", "--dest=org.freedesktop.DBus",
                "/org/freedesktop/DBus", "org.freedesktop.DBus.NameHasOwner",
                "string:org.erikreider.swaync.cc",
            ]).stdout:
                alive()
                assert time.monotonic() < deadline, "notification control API timeout"
                time.sleep(0.05)
            # The sandbox deliberately has no system bus, PulseAudio or devices.
            # Test the shell modules and CSS, not host hardware backends.
            bar_config = json.loads((share / "waybar.json").read_text())
            hardware_modules = {"network", "pulseaudio", "bluetooth", "battery"}
            bar_config["modules-right"] = [m for m in bar_config["modules-right"] if m not in hardware_modules]
            (root / "waybar.json").write_text(json.dumps(bar_config))
            start("waybar", ["waybar", "-l", "debug", "-c", str(root / "waybar.json"), "-s", str(share / "waybar.css")])
            start("dock", ["sfwbar", "-d", "-f", str(share / "dock.config"), "-c", str(share / "dock.css")])
            deadline = time.monotonic() + 20
            while "Bar configured" not in (root / "waybar.log").read_text():
                alive()
                assert time.monotonic() < deadline, "topbar did not map"
                time.sleep(0.1)
            assert "bar: move 'aqua' to output 'HEADLESS-1'" in (root / "dock.log").read_text()
            alive()
            time.sleep(0.3)
            run(["grim", str(root / "shell.png")])
            with Image.open(image) as before, Image.open(root / "shell.png") as after:
                difference = ImageChops.difference(before.convert("RGB"), after.convert("RGB"))
                width, height = after.size
                assert difference.crop((0, 0, width, 32)).getbbox(), "topbar is not visible"
                dock_bounds = difference.crop((0, height - 80, width, height)).getbbox()
                assert dock_bounds, "dock is not visible"
                assert 0 < dock_bounds[0] < dock_bounds[2] < width, "dock is not floating"
            run(["notify-send", "Aqua smoke test", "Isolated headless notification"])
            terminal = start("foot", ["foot", "--title=Aqua smoke", "sleep", "60"])
            time.sleep(0.5)
            alive()
            run(["grim", str(root / "desktop.png")])
            # Exercise the compositor's configured close binding on a real client.
            run(["wtype", "-M", "logo", "-k", "w", "-m", "logo"])
            terminal.wait(timeout=10)
            completed.append(processes.pop())

            launcher = start("launcher", ["fuzzel", "--config", str(share / "fuzzel.ini"), "--dmenu"], "Smoke test\n")
            time.sleep(0.5)
            alive()
            run(["wtype", "-k", "Escape"])
            launcher.wait(timeout=10)
            completed.append(processes.pop())

            for name, _, log in processes + completed:
                text = log.read_text()
                for error in ("parser error", "Unknown action", "Invalid action", "CSS parsing", "Theme parsing error", "unknown property"):
                    assert error.lower() not in text.lower(), f"{name}: {text}"
                if name == "labwc":
                    assert "[ERROR]" not in text, text
            # Theme file must have actually been found, not silently defaulted.
            assert str(desktop / "share/themes/Aqua/labwc/themerc") in (root / "labwc.log").read_text()
            result = Path(os.environ["out"])
            result.mkdir()
            for artifact in [*root.glob("*.log"), root / "desktop.png"]:
                shutil.copy2(artifact, result / artifact.name)
            print("Aqua headless: compositor, theme, wallpaper, dock, bar, notifications, launcher and close binding passed")
        except Exception:
            for name, _, log in processes + completed:
                print(f"--- {name} ---\n{log.read_text()}", file=sys.stderr)
            raise
        finally:
            for _, process, _ in reversed(processes):
                if process.poll() is None:
                    process.terminate()
            for _, process, _ in reversed(processes):
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


if __name__ == "__main__":
    main(Path(sys.argv[1]))
