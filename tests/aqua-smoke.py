"""Smoke-test Aqua's real clients without touching the live desktop or user bus."""

import json
import os
from pathlib import Path
import shutil
import socket
import stat
import struct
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

        def ui_state():
            return json.loads(run([str(desktop / "bin/aqua-windows"), "ui-state"]).stdout)

        def wait_ui(predicate):
            deadline = time.monotonic() + 10
            while True:
                state = ui_state()
                if predicate(state):
                    return state
                assert time.monotonic() < deadline, f"switcher timeout: {state}"
                time.sleep(0.02)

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
            window_service = start("windows", [str(desktop / "bin/aqua-windows"), "daemon"])
            deadline = time.monotonic() + 10
            while not (root / "aqua-windows/control.sock").exists():
                alive()
                assert time.monotonic() < deadline, "window service socket timeout"
                time.sleep(0.05)
            assert stat.S_IMODE((root / "aqua-windows").stat().st_mode) == 0o700
            assert stat.S_IMODE((root / "aqua-windows/control.sock").stat().st_mode) == 0o600
            duplicate = subprocess.run([str(desktop / "bin/aqua-windows"), "daemon"], env=env,
                                       capture_output=True, timeout=5)
            assert duplicate.returncode != 0 and b"another Aqua" in duplicate.stderr
            other_env = env | {"XDG_CURRENT_DESKTOP": "dwl"}
            outside = subprocess.run([str(desktop / "bin/aqua-windows"), "daemon"], env=other_env,
                                     capture_output=True, timeout=5)
            assert outside.returncode != 0 and b"restricted to Aqua" in outside.stderr

            # Invalid or truncated local messages must not execute anything or
            # bring down the service. Oversized frames are rejected before allocation.
            for packet in (struct.pack("!I", 0), struct.pack("!I", 65537),
                           struct.pack("!I", 1) + b"\xff", struct.pack("!I", 16) + b"a"):
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                    client.settimeout(3)
                    client.connect(str(root / "aqua-windows/control.sock"))
                    client.sendall(packet)
                    client.shutdown(socket.SHUT_WR)
                    assert not client.recv(1), "malformed request was accepted"
            assert window_state() == []

            # A terminated service leaves a stale socket; native operations still
            # work without it, and the next service instance recovers safely.
            window_service.terminate()
            finish(window_service)
            assert (root / "aqua-windows/control.sock").is_socket()
            assert window_state() == []
            unavailable = subprocess.run([str(desktop / "bin/aqua-windows"), "overview"], env=env,
                                         capture_output=True, timeout=5)
            assert unavailable.returncode == 3
            offline = start("offline", ["foot", "--app-id=aqua.offline", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            run([str(desktop / "bin/aqua-windows"), "hide-app"])
            wait_for(lambda s: s[0]["minimized"])
            run([str(desktop / "bin/aqua-windows"), "focus-app", "aqua.offline"])
            wait_for(lambda s: s[0]["active"] and not s[0]["minimized"])
            run([str(desktop / "bin/aqua-windows"), "close-window"])
            wait_for(lambda s: not s)
            finish(offline)
            window_service = start("windows-restarted", [str(desktop / "bin/aqua-windows"), "daemon"])
            deadline = time.monotonic() + 10
            while True:
                # With no windows, overview succeeds only through the service;
                # the native fallback deliberately reports it unavailable.
                ready = subprocess.run([str(desktop / "bin/aqua-windows"), "overview"], env=env,
                                       capture_output=True, timeout=5)
                if ready.returncode == 0:
                    break
                alive()
                assert time.monotonic() < deadline, "window service restart timeout"
                time.sleep(0.05)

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

            # Three apps distinguish real MRU order from creation order. Holding
            # Cmd freezes the order; repeating Tab only moves the selection.
            gamma = start("gamma", ["foot", "--app-id=aqua.gamma", "--title=Gamma", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            delta = start("delta", ["foot", "--app-id=aqua.delta", "--title=Delta", "sleep", "60"])
            wait_for(lambda s: len(s) == 2 and any(w["title"] == "Delta" and w["active"] for w in s))
            epsilon = start("epsilon", ["foot", "--app-id=aqua.epsilon", "--title=Epsilon", "sleep", "60"])
            snapshot = wait_for(lambda s: len(s) == 3 and any(w["title"] == "Epsilon" and w["active"] for w in s))
            ids = {w["title"]: w["id"] for w in snapshot}
            # Send a real modifier key as well as its mask: a modifiers-only
            # virtual keyboard has no pressed Super key in wl_keyboard.enter.
            hold = start("switch-held", ["wtype", "-M", "logo", "-P", "Super_L", "-k", "Tab", "-s", "1200", "-k", "Tab", "-s", "1200", "-p", "Super_L", "-m", "logo"])
            state = wait_ui(lambda s: s["visible"] and s["selected"] == ids["Delta"])
            assert state["order"] == [ids["Epsilon"], ids["Delta"], ids["Gamma"]]
            run(["grim", str(root / "switcher.png")])
            state = wait_ui(lambda s: s["visible"] and s["selected"] == ids["Gamma"])
            assert state["order"] == [ids["Epsilon"], ids["Delta"], ids["Gamma"]]
            finish(hold)
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Gamma" and w["active"] for w in s))
            chord("Tab", "logo")
            wait_for(lambda s: any(w["title"] == "Epsilon" and w["active"] for w in s))
            chord("Tab", "logo")
            wait_for(lambda s: any(w["title"] == "Gamma" and w["active"] for w in s))

            reverse = start("switch-reverse-cancel", ["wtype", "-M", "logo", "-P", "Super_L",
                                                     "-M", "shift", "-k", "Tab", "-s", "1500",
                                                     "-m", "shift", "-p", "Super_L", "-m", "logo"])
            state = wait_ui(lambda s: s["visible"] and s["selected"] == ids["Delta"])
            assert state["order"] == [ids["Gamma"], ids["Epsilon"], ids["Delta"]]
            chord("Escape")
            wait_ui(lambda s: not s["visible"])
            finish(reverse)
            wait_for(lambda s: any(w["title"] == "Gamma" and w["active"] for w in s))

            chord("Up", "ctrl")
            state = wait_ui(lambda s: s["visible"] and s["overview"])
            assert state["selected"] == ids["Gamma"]
            run(["grim", str(root / "overview.png")])
            chord("Right")
            wait_ui(lambda s: s["selected"] == ids["Epsilon"])
            chord("Return")
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Epsilon" and w["active"] for w in s))
            chord("Up", "ctrl")
            wait_ui(lambda s: s["visible"])
            chord("Escape")
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Epsilon" and w["active"] for w in s))

            # A selected app can close while the overlay is open without a stale
            # handle, an accidental activation or a crash.
            hold = start("switch-close", ["wtype", "-M", "logo", "-P", "Super_L", "-k", "Tab", "-s", "1200", "-p", "Super_L", "-m", "logo"])
            wait_ui(lambda s: s["visible"] and s["selected"] == ids["Gamma"])
            run([str(desktop / "bin/aqua-windows"), "close-app"])
            wait_for(lambda s: len(s) == 2)
            finish(gamma)
            state = wait_ui(lambda s: s["visible"] and len(s["order"]) == 2)
            assert ids["Gamma"] not in state["order"]
            finish(hold)
            wait_ui(lambda s: not s["visible"])
            for app, process in (("aqua.delta", delta), ("aqua.epsilon", epsilon)):
                run([str(desktop / "bin/aqua-windows"), "focus-app", app])
                run([str(desktop / "bin/aqua-windows"), "close-app"])
                finish(process)
            wait_for(lambda s: not s)

            # Dock actions raise existing windows instead of launching duplicates.
            pinned = []
            for app, action in (("Alacritty", "terminal-focus"), ("org.mozilla.firefox", "browser"), ("org.xfce.Thunar", "files")):
                process = start(action, ["foot", f"--app-id={app}", "sleep", "60"])
                pinned.append(process)
                wait_for(lambda s: any(w["app_id"] == app and w["active"] for w in s))
                run([str(desktop / "bin/aqua-windows"), "hide-app"])
                run([str(desktop / "bin/aqua-control"), action])
                wait_for(lambda s: any(w["app_id"] == app and w["active"] and not w["minimized"] for w in s))
                assert len(window_state()) == len(pinned)
            for app, process in zip(("Alacritty", "org.mozilla.firefox", "org.xfce.Thunar"), pinned):
                run([str(desktop / "bin/aqua-windows"), "focus-app", app])
                run([str(desktop / "bin/aqua-windows"), "close-app"])
                finish(process)
            wait_for(lambda s: not s)
            assert {p.name for p in (root / "aqua-windows").iterdir()} == {"lock", "control.sock"}

            # Hiding/restoring an app must preserve a sibling that was minimized
            # manually, even when it was that app's most recently used window.
            visible = start("restore-visible", ["foot", "--app-id=aqua.restore", "--title=Visible", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            manual = start("restore-manual", ["foot", "--app-id=aqua.restore", "--title=Manual", "sleep", "60"])
            wait_for(lambda s: len(s) == 2 and any(w["title"] == "Manual" and w["active"] for w in s))
            chord("m", "logo")
            wait_for(lambda s: any(w["title"] == "Manual" and w["minimized"] for w in s))
            chord("h", "logo")
            wait_for(lambda s: all(w["minimized"] for w in s))
            run([str(desktop / "bin/aqua-windows"), "focus-app", "aqua.restore"])
            wait_for(lambda s: any(w["title"] == "Visible" and w["active"] for w in s)
                     and any(w["title"] == "Manual" and w["minimized"] for w in s))
            chord("q", "logo")
            wait_for(lambda s: not s)
            finish(visible)
            finish(manual)

            # The overview closes its selected window, not the application that
            # happened to be focused before opening it. Overflow remains navigable.
            many = []
            for number in range(10):
                process = start(f"many-{number}", ["foot", f"--app-id=aqua.many.{number}",
                                                  f"--title=Window {number}", "sleep", "60"])
                many.append(process)
                wait_for(lambda s: len(s) == number + 1 and any(w["title"] == f"Window {number}" and w["active"] for w in s))
            chord("Up", "ctrl")
            state = wait_ui(lambda s: s["visible"] and s["overview"])
            assert len(state["order"]) == 10
            chord("Down")
            wait_ui(lambda s: s["selected"] == state["order"][4])
            chord("Down")
            wait_ui(lambda s: s["selected"] == state["order"][8])
            run(["grim", str(root / "overview-overflow.png")])
            chord("w", "logo")
            snapshot = wait_for(lambda s: len(s) == 9)
            assert any(w["title"] == "Window 9" for w in snapshot), "overview closed the previously focused window"
            assert not any(w["title"] == "Window 1" for w in snapshot), "overview did not close the selected window"
            finish(many[1])
            chord("Escape")
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Window 9" and w["active"] for w in s))

            # Cmd+Tab must keep every app selectable even beyond a screen-wide row.
            hold = start("switch-overflow", ["wtype", "-M", "logo", "-P", "Super_L", "-k", "Tab",
                                             "-s", "3500", "-p", "Super_L", "-m", "logo"])
            state = wait_ui(lambda s: s["visible"] and not s["overview"])
            for _ in range(7):
                chord("Right")
            wait_ui(lambda s: s["selected"] == state["order"][8])
            run(["grim", str(root / "switcher-overflow.png")])
            finish(hold)
            wait_ui(lambda s: not s["visible"])
            for number, process in enumerate(many):
                if number == 1:
                    continue
                run([str(desktop / "bin/aqua-windows"), "focus-app", f"aqua.many.{number}"])
                run([str(desktop / "bin/aqua-windows"), "close-app"])
                finish(process)
            wait_for(lambda s: not s)

            # Screenshot modifier variants must not collide with workspace keys:
            # Cmd+Shift+3 saves; adding Ctrl copies without leaving another file.
            chord("3", "logo", "shift")
            def screenshot_complete(_):
                files = list(root.rglob("Aqua-*.png"))
                if not files:
                    return False
                try:
                    with Image.open(files[0]) as picture:
                        picture.load()
                    return True
                except (OSError, ValueError):
                    return False
            wait_for(screenshot_complete)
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
                if name.startswith("windows"):
                    assert not text.strip(), f"unexpected window service diagnostics: {text}"
                if name == "dock":
                    assert "Negative content width" not in text, text
                    assert "application-x-executable" in text, "unknown app icon fallback was not drawn"
            # Theme file must have actually been found, not silently defaulted.
            assert str(desktop / "share/themes/Aqua/labwc/themerc") in (root / "labwc.log").read_text()
            result = Path(os.environ["out"])
            result.mkdir()
            for artifact in [*root.glob("*.log"), root / "desktop.png", root / "switcher.png", root / "overview.png",
                             root / "switcher-overflow.png", root / "overview-overflow.png"]:
                shutil.copy2(artifact, result / artifact.name)
            print("Aqua headless: MRU switcher, held-Cmd cycling, overview, run-or-raise, app hiding/closing and screenshots passed")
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
