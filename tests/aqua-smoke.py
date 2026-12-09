"""Smoke-test Aqua's real clients without touching the live desktop or user bus."""

import json
import os
from pathlib import Path
import shutil
import select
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
            AQUA_SESSION_PATH=env["PATH"],
            DCONF_PROFILE=str(share / "dconf-profile"),
            FONTCONFIG_FILE=str(share / "fonts.conf"),
            GTK_THEME="WhiteSur-Dark",
            GDK_BACKEND="wayland",
            GTK_A11Y="none",
            WLR_BACKENDS="headless",
            WLR_HEADLESS_OUTPUTS="1",
            WLR_RENDERER="pixman",
            LABWC_UPDATE_ACTIVATION_ENV="0",
            NO_AT_BRIDGE="1",
        )
        # Install synthetic desktop metadata before GTK/GIO build their caches.
        applications = root / "data/applications"
        applications.mkdir(parents=True)
        icon = root / "data/icons/hicolor/64x64/apps/aqua-fixture.png"
        icon.parent.mkdir(parents=True)
        icon_color = (253, 17, 181)
        Image.new("RGB", (64, 64), icon_color).save(icon)
        (applications / "org.example.DifferentName.desktop").write_text(
            "[Desktop Entry]\nType=Application\nName=Aqua icon fixture\n"
            "Exec=foot\nIcon=aqua-fixture\nStartupWMClass=Aqua.Fixture\nActions=fixture;\n"
            '[Desktop Action fixture]\nName=Launch fixture window\nExec=foot --app-id=aqua.desktop-action --title="Desktop action" sleep 60\n')
        processes = []
        completed = []

        def start(name, command, input_text=None, interactive=False, service=False):
            log = root / f"{name}.log"
            process_env = env
            if service:
                # Model the systemd PATH that caused real user-profile desktop
                # entries (Exec=firefox) to disappear from GDesktopAppInfo.
                process_env = env | {"PATH": env["AQUA_TEST_MINIMAL_PATH"]}
                command = [shutil.which("bash", path=env["PATH"]), "-eu", "-c",
                           '. "$AQUA_CONFIG_DIR/session-path.sh"\nexec "$@"', "aqua-service", *command]
            with log.open("w") as output:
                process = subprocess.Popen(command, env=process_env, stdout=subprocess.PIPE if interactive else output, stderr=output,
                                           stdin=subprocess.PIPE if input_text is not None or interactive else subprocess.DEVNULL,
                                           bufsize=0)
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

        def pointer_at(x, y):
            # Confined to the private headless compositor, never the live seat.
            pointer_command(f"move {x} {y}")

        def pointer_reply():
            readable, _, _ = select.select([pointer.stdout], [], [], 5)
            assert readable, "virtual pointer response timeout"
            return pointer.stdout.readline()

        def pointer_command(command):
            pointer.stdin.write((command + "\n").encode())
            pointer.stdin.flush()
            assert pointer_reply() == b"ok\n", f"virtual pointer rejected {command}"

        def window_state():
            return json.loads(run([str(desktop / "bin/aqua-windows"), "list"]).stdout)

        def ui_state():
            return json.loads(run([str(desktop / "bin/aqua-windows"), "ui-state"]).stdout)

        def dock_state():
            return json.loads(run([str(desktop / "bin/aqua-windows"), "dock-state"]).stdout)

        def wait_dock(predicate):
            deadline = time.monotonic() + 10
            while True:
                try:
                    state = dock_state()
                except subprocess.CalledProcessError as error:
                    # A restarted dock replaces its stale socket asynchronously.
                    assert error.returncode == 3 and time.monotonic() < deadline
                    alive()
                    time.sleep(0.03)
                    continue
                if state["layoutReady"] and predicate(state):
                    return state
                assert time.monotonic() < deadline, f"dock timeout: {state}"
                time.sleep(0.03)

        def dock_menu_choose(label, pointer=False):
            state = wait_dock(lambda s: label in s["menu"])
            time.sleep(0.6)  # GTK3's menu-opening guard applies to real inputs.
            chord("Home")
            for _ in range(state["menu"].index(label)):
                chord("Down")
            if pointer:
                deadline = time.monotonic() + 5
                while True:
                    run(["grim", str(root / "menu-selected.png")])
                    with Image.open(root / "menu-selected.png") as picture:
                        blue = [(i % picture.width, i // picture.width)
                                for i, color in enumerate(picture.convert("RGB").get_flattened_data())
                                if color == (52, 120, 246)]
                    if blue:
                        break
                    assert time.monotonic() < deadline, "menu keyboard selection did not render"
                    time.sleep(0.03)
                pointer_at(sum(x for x, _ in blue) // len(blue), sum(y for _, y in blue) // len(blue))
                pointer_command("click left")
            else:
                chord("Return")
            wait_dock(lambda s: not s["menu"])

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
            for family in ("Inter", "Iosevka", "Symbols Nerd Font Mono", "Noto Color Emoji"):
                matched, filename = run(["fc-match", "-f", "%{family}\n%{file}", family]).stdout.decode().splitlines()
                assert family in matched, f"{family}: silently substituted {matched}"
                assert Path(filename).is_file(), f"{family}: fontconfig returned an unreadable font: {filename}"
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
            # Keep keyboard capability present when pointer menus acquire their
            # seat grab. Individual wtype commands still drive the actual keys.
            start("keyboard", ["wtype", "-s", "600000"])
            pointer = start("pointer", ["aqua-test-pointer", "1280", "720"], interactive=True)
            assert pointer_reply() == b"ready\n"
            window_service = start("windows", [str(desktop / "bin/aqua-windows"), "daemon"], service=True)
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
            window_service = start("windows-restarted", [str(desktop / "bin/aqua-windows"), "daemon"], service=True)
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

            start("wallpaper", ["swaybg", "-m", "fill", "-i", str(share / "wallpaper")], service=True)
            image = root / "wallpaper.png"
            deadline = time.monotonic() + 10
            while True:
                alive()
                run(["grim", str(image)])
                with Image.open(image) as wallpaper:
                    # getcolors returns None if the image exceeds the limit.
                    if wallpaper.convert("RGB").getcolors(100) is None:
                        break
                assert time.monotonic() < deadline, "wallpaper did not render"
                time.sleep(0.05)

            start("swaync", ["swaync", "-c", str(share / "notifications.json"), "-s", str(share / "notifications.css")], service=True)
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
            start("waybar", ["waybar", "-l", "debug", "-c", str(root / "waybar.json"), "-s", str(share / "waybar.css")], service=True)
            dock_process = start("dock", [str(desktop / "bin/aqua-dock")], service=True)
            deadline = time.monotonic() + 10
            while not (root / "aqua-dock/control.sock").exists():
                alive()
                assert time.monotonic() < deadline, "dock socket timeout"
                time.sleep(0.05)
            wait_dock(lambda s: s["visible"] and len(s["items"]) == 5)
            assert stat.S_IMODE((root / "aqua-dock").stat().st_mode) == 0o700
            assert stat.S_IMODE((root / "aqua-dock/control.sock").stat().st_mode) == 0o600
            duplicate = subprocess.run([str(desktop / "bin/aqua-dock")], env=env, capture_output=True, timeout=5)
            assert duplicate.returncode != 0 and b"another Aqua" in duplicate.stderr
            outside = subprocess.run([str(desktop / "bin/aqua-dock")], env=other_env, capture_output=True, timeout=5)
            assert outside.returncode != 0 and b"restricted to Aqua" in outside.stderr
            deadline = time.monotonic() + 20
            while "Bar configured" not in (root / "waybar.log").read_text():
                alive()
                assert time.monotonic() < deadline, "topbar did not map"
                time.sleep(0.1)
            alive()
            chord("F3", "ctrl")
            wait_dock(lambda s: s["keyboard"] and s["focused"])
            chord("End")
            wait_dock(lambda s: s["selected"] == 4)
            chord("Escape")
            wait_dock(lambda s: not s["keyboard"])
            time.sleep(0.3)
            run(["grim", str(root / "shell.png")])
            browser_icon = dock_state()["items"][2]
            with Image.open(root / "shell.png") as picture:
                x, y = browser_icon["x"], browser_icon["y"]
                pixels = picture.convert("RGB").crop((x - 20, y - 25, x + 20, y + 15)).get_flattened_data()
                assert sum(r > 180 and 40 < g < 190 and b < 100 for r, g, b in pixels) > 20, "Firefox SVG fell back to a generic icon (missing SVG loader)"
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
                red = [(i % screenshot.width, i // screenshot.width)
                       for i, pixel in enumerate(screenshot.convert("RGB").get_flattened_data())
                       if pixel == (255, 95, 87)]
                title_x = min(x for x, _ in red) + 150
                title_y = min(y for _, y in red) + 5
            pointer_at(title_x, title_y)
            pointer_command("click left")
            pointer_command("click left")
            wait_for(lambda s: len(s) == 1 and s[0]["maximized"])
            time.sleep(0.1)
            run(["grim", str(root / "maximized.png")])
            with Image.open(root / "wallpaper.png") as wallpaper, Image.open(root / "maximized.png") as picture:
                sample = (0, picture.height - 40)
                assert picture.convert("RGB").getpixel(sample) == wallpaper.convert("RGB").getpixel(sample), "maximized window extends under the permanently visible dock"
            chord("f", "logo", "ctrl")
            wait_for(lambda s: len(s) == 1 and s[0]["fullscreen"])
            time.sleep(0.1)
            run(["grim", str(root / "fullscreen.png")])
            with Image.open(root / "fullscreen.png") as picture:
                picture = picture.convert("RGB")
                background = picture.getpixel((10, picture.height // 2))
                assert picture.getpixel((0, picture.height - 40)) == background, "fullscreen still reserves dock space"
                assert picture.getpixel((picture.width // 2, picture.height - 40)) == background, "dock overlays fullscreen content"
            chord("f", "logo", "ctrl")
            wait_for(lambda s: not any(w["fullscreen"] for w in s))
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
            active_app = json.loads(run([str(desktop / "bin/aqua-windows"), "active-app"]).stdout)
            assert active_app == {"text": "aqua.beta", "tooltip": 'Beta "quoted": $not_a_command'}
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
                index = {"terminal-focus": 3, "browser": 2, "files": 0}[action]
                state = wait_dock(lambda s: s["items"][index]["windows"] == 1)
                assert len(state["items"]) == 5, "pinned app appeared twice"
                assert state["items"][index]["active"], "running/active pin was not updated"
                run([str(desktop / "bin/aqua-windows"), "hide-app"])
                button = state["items"][index]
                pointer_at(button["x"], button["y"])
                pointer_command("click left")
                wait_for(lambda s: any(w["app_id"] == app and w["active"] and not w["minimized"] for w in s))
                assert len(window_state()) == len(pinned), "dock launched a duplicate pinned app"
            for app, process in zip(("Alacritty", "org.mozilla.firefox", "org.xfce.Thunar"), pinned):
                run([str(desktop / "bin/aqua-windows"), "focus-app", app])
                run([str(desktop / "bin/aqua-windows"), "close-app"])
                finish(process)
            wait_for(lambda s: not s)
            assert {p.name for p in (root / "aqua-windows").iterdir()} == {"lock", "control.sock"}

            # Real GTK lookup/rendering, not just a path-exists assertion. The
            # desktop filename intentionally differs from the client's app_id.
            watcher = start("active-watch", [str(desktop / "bin/aqua-windows"), "watch-active-app"], interactive=True)

            def wait_active_event(text, tooltip):
                deadline = time.monotonic() + 5
                while True:
                    readable, _, _ = select.select([watcher.stdout], [], [], max(0, deadline - time.monotonic()))
                    assert readable, f"active-app event timeout: {text}"
                    line = watcher.stdout.readline()
                    assert line, "active-app event stream exited"
                    state = json.loads(line)
                    if state == {"text": text, "tooltip": tooltip}:
                        return

            wait_active_event("Aqua", "Aqua desktop")
            fixture = start("icon-fixture", ["foot", "--app-id=Aqua.Fixture", "--title=Icon fixture", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            wait_active_event("Aqua icon fixture", "Icon fixture")
            active_app = json.loads(run([str(desktop / "bin/aqua-windows"), "active-app"]).stdout)
            assert active_app["text"] == "Aqua icon fixture", active_app
            chord("Up", "ctrl")
            wait_ui(lambda s: s["visible"] and s["overview"])
            deadline = time.monotonic() + 5
            while True:
                run(["grim", str(root / "icons.png")])
                with Image.open(root / "icons.png") as picture:
                    if icon_color in set(picture.convert("RGB").crop((0, 80, picture.width, picture.height - 100)).get_flattened_data()):
                        break
                assert time.monotonic() < deadline, "app icon did not render through StartupWMClass/hicolor lookup"
                time.sleep(0.05)
            chord("Escape")
            wait_ui(lambda s: not s["visible"])
            state = wait_dock(lambda s: any(i["name"] == "Aqua icon fixture" for i in s["items"]))
            target = next(i for i in state["items"] if i["name"] == "Aqua icon fixture")
            pointer_at(target["x"], target["y"])
            pointer_command("click right")
            dock_menu_choose("Launch fixture window")
            wait_for(lambda s: len(s) == 2 and any(w["title"] == "Desktop action" for w in s))
            run([str(desktop / "bin/aqua-windows"), "close-app", "aqua.desktop-action"])
            wait_for(lambda s: len(s) == 1)
            state = wait_dock(lambda s: len(s["items"]) == 6)
            target = state["items"][-1]
            pointer_at(target["x"], target["y"])
            pointer_command("click right")
            wait_dock(lambda s: "Close Window" in s["menu"])
            # Keep the actual menu open while its target disappears. IDs, not
            # freed handles or a fallback to some other focus, back its actions.
            run([str(desktop / "bin/aqua-windows"), "close-app", "Aqua.Fixture"])
            wait_for(lambda s: not s)
            dock_menu_choose("Close Window")
            finish(fixture)
            wait_active_event("Aqua", "Aqua desktop")
            watcher.terminate()
            finish(watcher)

            # Native dock: one running item per app, real pointer activation,
            # keyboard menus and explicitly targeted background-app actions.
            dock_one = start("dock-one", ["foot", "--app-id=aqua.dock-multi", "--title=Dock one", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            dock_two = start("dock-two", ["foot", "--app-id=aqua.dock-multi", "--title=Dock two", "sleep", "60"])
            wait_for(lambda s: len(s) == 2 and any(w["title"] == "Dock two" and w["active"] for w in s))
            run([str(desktop / "bin/aqua-windows"), "hide-app"])
            wait_for(lambda s: all(w["minimized"] for w in s))
            time.sleep(0.2)
            run(["grim", str(root / "dock-hidden.png")])
            state = wait_dock(lambda s: s["items"][-1]["windows"] == 2)
            assert len(state["items"]) == 6, "one app's windows did not form one dock item"
            task_x, task_y = state["items"][-1]["x"], state["items"][-1]["y"]
            pointer_at(task_x, task_y)
            pointer_command("click left")
            wait_for(lambda s: len(s) == 2 and any(w["active"] and not w["minimized"] for w in s))
            pointer_command("click right")
            # GTK3 intentionally ignores the first release within its 500ms
            # menu-opening guard; wait before choosing a distinct menu action.
            time.sleep(0.6)
            assert len(window_state()) == 2, "right click closed a window instead of opening its menu"
            run(["grim", str(root / "dock-menu.png")])
            dock_menu_choose("Close Window")
            wait_for(lambda s: len(s) == 1)
            closed = [p for p in (dock_one, dock_two) if p.poll() is not None]
            assert len(closed) == 1, "dock menu did not close exactly one window"
            finish(closed[0])
            unrelated = start("dock-unrelated", ["foot", "--app-id=aqua.unrelated", "--title=Unrelated", "sleep", "60"])
            wait_for(lambda s: len(s) == 2 and any(w["title"] == "Unrelated" and w["active"] for w in s))
            state = wait_dock(lambda s: len(s["items"]) == 7)
            target = next(item for item in state["items"] if item["name"] == "aqua.dock-multi")
            pointer_at(target["x"], target["y"])
            pointer_command("click right")
            dock_menu_choose("Hide")
            wait_for(lambda s: any(w["app_id"] == "aqua.dock-multi" and w["minimized"] for w in s)
                     and any(w["title"] == "Unrelated" and not w["minimized"] for w in s))
            pointer_command("click right")
            dock_menu_choose("Restore Window")
            wait_for(lambda s: any(w["app_id"] == "aqua.dock-multi" and w["active"] and not w["minimized"] for w in s))
            pointer_command("click right")
            dock_menu_choose("Zoom Window", pointer=True)
            wait_for(lambda s: any(w["app_id"] == "aqua.dock-multi" and w["maximized"] for w in s)
                     and all(not w["maximized"] for w in s if w["title"] == "Unrelated"))
            pointer_at(target["x"], target["y"])
            pointer_command("click right")
            dock_menu_choose("Unzoom Window")
            wait_for(lambda s: not any(w["maximized"] for w in s))
            pointer_command("click right")
            dock_menu_choose("Hide Others")
            wait_for(lambda s: any(w["title"] == "Unrelated" and w["minimized"] for w in s)
                     and any(w["app_id"] == "aqua.dock-multi" and not w["minimized"] for w in s))
            pointer_command("click right")
            dock_menu_choose("Quit")
            wait_for(lambda s: len(s) == 1 and s[0]["title"] == "Unrelated")
            finish(dock_two if closed[0] is dock_one else dock_one)
            assert unrelated.poll() is None, "dock acted on unrelated background focus"
            # A disappeared explicit selector must never fall back to focus.
            missing = subprocess.run([str(desktop / "bin/aqua-windows"), "close-app", "aqua.dock-multi"], env=env, timeout=5)
            assert missing.returncode == 5 and unrelated.poll() is None
            run([str(desktop / "bin/aqua-windows"), "close-app", "aqua.unrelated"])
            finish(unrelated)
            wait_for(lambda s: not s)
            pointer_at(0, 0)

            # Ctrl+F3 owns keyboard focus only while navigating the dock. Extra
            # pin arguments remain literal, then its running window reuses it.
            chord("F3", "ctrl")
            wait_dock(lambda s: s["keyboard"])
            chord("Home")
            chord("End")
            wait_dock(lambda s: s["selected"] == 4)
            chord("Return")
            wait_dock(lambda s: not s["keyboard"])
            wait_for(lambda s: len(s) == 1 and s[0]["title"] == 'Literal $not_a_command; "quoted"')
            state = wait_dock(lambda s: s["items"][4]["windows"] == 1)
            assert len(state["items"]) == 5, "extra pin did not merge its running app"
            chord("F3", "ctrl")
            wait_dock(lambda s: s["keyboard"])
            chord("End")
            chord("Up")
            dock_menu_choose("Quit")
            wait_for(lambda s: not s)
            chord("F3", "ctrl")
            wait_dock(lambda s: s["keyboard"])
            chord("Escape")
            wait_dock(lambda s: not s["keyboard"])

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

            # Native compositor actions target the background window while a
            # layer-shell overview has focus; Aqua must act on its selection.
            action_one = start("action-one", ["foot", "--app-id=aqua.actions", "--title=Action one", "sleep", "60"])
            wait_for(lambda s: len(s) == 1 and s[0]["active"])
            action_two = start("action-two", ["foot", "--app-id=aqua.actions", "--title=Action two", "sleep", "60"])
            snapshot = wait_for(lambda s: len(s) == 2 and any(w["title"] == "Action two" and w["active"] for w in s))
            action_ids = {w["title"]: w["id"] for w in snapshot}
            chord("Up", "ctrl")
            wait_ui(lambda s: s["visible"])
            chord("Right")
            wait_ui(lambda s: s["selected"] == action_ids["Action one"])
            chord("f", "logo", "ctrl")
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Action one" and w["fullscreen"] and w["active"] for w in s)
                     and all(not w["fullscreen"] for w in s if w["title"] == "Action two"))
            chord("f", "logo", "ctrl")
            wait_for(lambda s: not any(w["fullscreen"] for w in s))
            chord("Up", "ctrl")
            wait_ui(lambda s: s["visible"])
            chord("Right")
            wait_ui(lambda s: s["selected"] == action_ids["Action two"])
            chord("m", "logo")
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: any(w["title"] == "Action two" and w["minimized"] for w in s)
                     and any(w["title"] == "Action one" and not w["minimized"] for w in s))
            hold = start("switch-hide", ["wtype", "-M", "logo", "-P", "Super_L", "-k", "Tab",
                                         "-s", "1200", "-p", "Super_L", "-m", "logo"])
            wait_ui(lambda s: s["visible"])
            run([str(desktop / "bin/aqua-windows"), "hide-app"])
            wait_ui(lambda s: not s["visible"])
            wait_for(lambda s: all(w["minimized"] for w in s))
            finish(hold)
            assert all(w["minimized"] for w in window_state()), "Cmd release undid Hide App"
            run([str(desktop / "bin/aqua-windows"), "focus-app", "aqua.actions"])
            chord("q", "logo")
            wait_for(lambda s: not s)
            finish(action_one)
            finish(action_two)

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

            # A second real dock exercises auto-hide, edge reveal, held keyboard
            # and menu focus, the icon-size limit and a screen-wide overflow.
            dock_process.terminate()
            finish(dock_process)
            auto_share = root / "autohide"
            auto_share.mkdir()
            for asset in share.iterdir():
                if asset.name != "dock.json":
                    (auto_share / asset.name).symlink_to(asset)
            auto_config = json.loads((share / "dock.json").read_text())
            auto_config.update(hideDelay=300, iconSize=64)
            auto_config["pins"] += [auto_config["pins"][-1] | {"name": f"Overflow {n}"} for n in range(20)]
            (auto_share / "dock.json").write_text(json.dumps(auto_config))
            env["AQUA_CONFIG_DIR"] = str(auto_share)
            dock_process = start("dock-autohide", [str(desktop / "bin/aqua-dock")], service=True)
            env["AQUA_CONFIG_DIR"] = str(share)
            pointer_at(0, 100)
            wait_dock(lambda s: len(s["items"]) == 25 and not s["visible"])
            pointer_at(640, 719)
            wait_dock(lambda s: s["visible"])
            pointer_at(640, 680)
            time.sleep(0.5)
            assert dock_state()["visible"], "auto-hide hid the hovered dock"
            pointer_at(0, 100)
            wait_dock(lambda s: not s["visible"])
            chord("F3", "ctrl")
            wait_dock(lambda s: s["visible"] and s["keyboard"])
            chord("End")
            state = wait_dock(lambda s: s["selected"] == 24)
            # Wait for the viewport allocation after keyboard scrolling.
            time.sleep(0.2)
            state = dock_state()
            assert 0 < state["items"][-1]["x"] < 1280, "overflow selection was outside viewport"
            run(["grim", str(root / "dock-overflow.png")])
            with Image.open(root / "wallpaper.png") as wallpaper, Image.open(root / "dock-overflow.png") as picture:
                difference = ImageChops.difference(wallpaper.convert("RGB"), picture.convert("RGB"))
                bounds = difference.crop((0, picture.height - 150, picture.width, picture.height)).getbbox()
                assert bounds and 0 < bounds[0] < bounds[2] < picture.width, "overflow dock lost its floating frame"
            chord("Up")
            wait_dock(lambda s: "Open" in s["menu"])
            time.sleep(0.5)
            assert dock_state()["visible"], "auto-hide dismissed a keyboard menu"
            chord("Escape")
            wait_dock(lambda s: not s["menu"] and not s["keyboard"])
            wait_dock(lambda s: not s["visible"])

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
                for error in ("parser error", "Unknown action", "Invalid action", "CSS parsing", "Theme parsing error", "unknown property",
                              "failed to create cairo scaled font", "font_face status", "Error loading icon"):
                    assert error.lower() not in text.lower(), f"{name}: {text}"
                if name == "labwc":
                    assert "[ERROR]" not in text, text
                if name.startswith("windows"):
                    assert not text.strip(), f"unexpected window service diagnostics: {text}"
                if name.startswith("dock"):
                    assert "GLib-CRITICAL" not in text and "Gtk-CRITICAL" not in text, text
                    assert "Negative content width" not in text, text
            # Theme file must have actually been found, not silently defaulted.
            assert str(desktop / "share/themes/Aqua/labwc/themerc") in (root / "labwc.log").read_text()
            result = Path(os.environ["out"])
            result.mkdir()
            for artifact in [*root.glob("*.log"), root / "desktop.png", root / "switcher.png", root / "overview.png",
                             root / "switcher-overflow.png", root / "overview-overflow.png", root / "icons.png", root / "dock-menu.png", root / "dock-overflow.png", root / "maximized.png", root / "fullscreen.png"]:
                shutil.copy2(artifact, result / artifact.name)
            print("Aqua headless: packaged fonts/icons, pointer dock/menu actions, selected-window actions, MRU switching, app hiding and screenshots passed")
        except Exception:
            # `nix build --keep-failed` retains synthetic screenshots for visual
            # diagnosis. No images are taken from the user's real compositor.
            failure = Path(os.environ.get("NIX_BUILD_TOP", root.parent)) / "aqua-failure"
            failure.mkdir(exist_ok=True)
            try:
                print(f"Dock failure state: {dock_state()}", file=sys.stderr)
                run(["grim", str(root / "failure.png")])
            except Exception:
                pass
            for artifact in root.glob("*.png"):
                shutil.copy2(artifact, failure / artifact.name)
            print(f"Aqua failure screenshots: {failure}", file=sys.stderr)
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
