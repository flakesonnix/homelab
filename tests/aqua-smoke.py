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
            GTK_THEME="WhiteSur-Dark",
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

        def chord(symbol, *modifiers):
            arguments = ["wtype"]
            for modifier in modifiers:
                arguments += ["-M", modifier]
            arguments += ["-k", symbol]
            for modifier in reversed(modifiers):
                arguments += ["-m", modifier]
            run(arguments)

        def window_state():
            return json.loads(run([str(desktop / "bin/aqua-windows"), "list"]).stdout)

        def wait_for(predicate):
            deadline = time.monotonic() + 10
            while True:
                snapshot = window_state()
                if predicate(snapshot):
                    return snapshot
                assert time.monotonic() < deadline, f"window state timeout: {snapshot}"
                time.sleep(0.05)

        def finish(process):
            process.wait(timeout=10)
            entry = next(entry for entry in processes if entry[1] is process)
            processes.remove(entry)
            completed.append(entry)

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
            with Image.open(root / "desktop.png") as screenshot:
                colors = set(screenshot.convert("RGB").get_flattened_data())
                assert {(255, 95, 87), (254, 188, 46), (40, 200, 64)} <= colors, "traffic lights did not render"
            # Exercise the compositor's configured close binding on a real client.
            run(["wtype", "-M", "logo", "-k", "w", "-m", "logo"])
            terminal.wait(timeout=10)
            completed.append(processes.pop())

            # Two independent processes with one app_id must form one app, while
            # a different app stays untouched by close/hide operations.
            alpha1 = start("alpha-one", ["foot", "--app-id=aqua.alpha", "--title=Alpha one", "sleep", "60"])
            wait_for(lambda s: len(s) == 1)
            alpha2 = start("alpha-two", ["foot", "--app-id=aqua.alpha", "--title=Alpha two", "sleep", "60"])
            wait_for(lambda s: len(s) == 2)
            beta = start("beta", ["foot", "--app-id=aqua.beta", '--title=Beta "quoted": $not_a_command', "sleep", "60"])
            wait_for(lambda s: len(s) == 3 and any(w["app_id"] == "aqua.beta" and w["active"] for w in s))
            chord("Tab", "logo")
            wait_for(lambda s: any(w["app_id"] == "aqua.alpha" and w["active"] for w in s))
            chord("Tab", "logo")
            wait_for(lambda s: any(w["app_id"] == "aqua.beta" and w["active"] for w in s))
            chord("Tab", "logo", "shift")
            wait_for(lambda s: any(w["app_id"] == "aqua.alpha" and w["active"] for w in s))
            chord("h", "logo")
            wait_for(lambda s: all(w["minimized"] for w in s if w["app_id"] == "aqua.alpha"))
            chord("Tab", "logo")
            wait_for(lambda s: all(not w["minimized"] for w in s if w["app_id"] == "aqua.alpha"))
            chord("h", "logo", "alt")
            wait_for(lambda s: all(w["minimized"] for w in s if w["app_id"] == "aqua.beta"))
            focused_title = next(w["title"] for w in window_state() if w["active"])
            chord("grave", "logo")
            wait_for(lambda s: any(w["app_id"] == "aqua.alpha" and w["active"] and w["title"] != focused_title for w in s))
            chord("f", "logo", "ctrl")
            wait_for(lambda s: any(w["fullscreen"] for w in s if w["active"]))
            chord("f", "logo", "ctrl")
            wait_for(lambda s: not any(w["fullscreen"] for w in s))
            chord("m", "logo")
            wait_for(lambda s: sum(w["minimized"] for w in s if w["app_id"] == "aqua.alpha") == 1)
            chord("w", "logo")
            wait_for(lambda s: sum(w["app_id"] == "aqua.alpha" for w in s) == 1)
            alpha3 = start("alpha-three", ["foot", "--app-id=aqua.alpha", "--title=Alpha three", "sleep", "60"])
            wait_for(lambda s: len(s) == 3 and any(w["title"] == "Alpha three" and w["active"] for w in s))
            chord("q", "logo")
            snapshot = wait_for(lambda s: len(s) == 1 and s[0]["app_id"] == "aqua.beta")
            assert snapshot[0]["title"] == 'Beta "quoted": $not_a_command'
            for process in (alpha1, alpha2, alpha3):
                finish(process)
            assert beta.poll() is None, "Cmd+Q closed an unrelated app"
            chord("Tab", "logo")
            wait_for(lambda s: s[0]["active"])
            chord("q", "logo")
            wait_for(lambda s: not s)
            finish(beta)

            # Screenshot modifier variants must not collide with workspace keys:
            # Cmd+Shift+3 saves; adding Ctrl copies without leaving another file.
            chord("3", "logo", "shift")
            wait_for(lambda s: bool(list(root.rglob("Aqua-*.png"))))
            saved_screenshots = list(root.rglob("Aqua-*.png"))
            assert len(saved_screenshots) == 1
            with Image.open(saved_screenshots[0]) as screenshot:
                screenshot.verify()
            chord("3", "logo", "ctrl", "shift")
            deadline = time.monotonic() + 10
            while True:
                clipboard = subprocess.run(["wl-paste", "--type", "image/png"], env=env,
                                           capture_output=True, timeout=5)
                if clipboard.returncode == 0 and clipboard.stdout.startswith(b"\x89PNG"):
                    break
                assert time.monotonic() < deadline, "clipboard screenshot timeout"
                time.sleep(0.05)
            assert list(root.rglob("Aqua-*.png")) == saved_screenshots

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
            print("Aqua headless: shell, launcher, app switching/hiding, fullscreen, screenshot variants and Cmd+W versus Cmd+Q passed")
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
