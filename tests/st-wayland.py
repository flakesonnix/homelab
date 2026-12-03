"""Launch dwl's configured st shortcut on a private, XWayland-free compositor."""
import curses
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time
import tty


def observe():
    root = Path(os.environ["ST_TEST_ROOT"])
    tty.setraw(0)
    curses.setupterm()
    state = {
        "term": os.environ["TERM"],
        "display": os.environ.get("DISPLAY"),
        "colors": curses.tigetnum("colors"),
    }
    # Set a known title and background; leave visible text to verify rendering.
    os.write(1, b"\033]2;st-wayland-test\007\033[48;2;17;34;51m\033[2J\033[H"
                b"\033[38;2;255;255;255mWayland st: UTF-8 \xc3\xa9\r\n")
    # ANSI swatches must use the same resolved palette as Alacritty/Stylix.
    for code in (*range(40, 48), *range(100, 108)):
        os.write(1, f"\033[{code}m  ".encode())
    signal.signal(signal.SIGWINCH, lambda *_: None)
    with (root / "input").open("ab", buffering=0) as output:
        while True:
            size = os.get_terminal_size(0)
            state.update(columns=size.columns, rows=size.lines)
            temporary = root / "state.tmp"
            temporary.write_text(json.dumps(state))
            temporary.replace(root / "state.json")
            if select.select([0], [], [], 0.05)[0]:
                data = os.read(0, 4096)
                if not data:
                    return
                output.write(data)


def run(compositor, observer):
    from PIL import Image

    with tempfile.TemporaryDirectory(prefix="st-wayland-") as directory:
        root = Path(directory)
        env = os.environ.copy()
        for name in ("DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET",
                     "DBUS_SESSION_BUS_ADDRESS", "XDG_ACTIVATION_TOKEN"):
            env.pop(name, None)
        env.update(
            HOME=str(root), XDG_RUNTIME_DIR=str(root), ST_TEST_ROOT=str(root),
            XDG_CONFIG_HOME=str(root / "config"),
            XDG_CACHE_HOME=str(root / "cache"),
            XDG_DATA_HOME=str(root / "data"),
            XDG_DATA_DIRS=str(root / "empty-data"),
            WLR_BACKENDS="headless", WLR_HEADLESS_OUTPUTS="1",
            WLR_RENDERER="pixman", SHELL=observer,
        )
        status_path = root / "status"
        log_path = root / "compositor.log"
        with status_path.open("w") as status, log_path.open("w") as log:
            process = subprocess.Popen([compositor], env=env, stdout=status, stderr=log)

            def until(predicate, description):
                deadline = time.monotonic() + 15
                while time.monotonic() < deadline:
                    assert process.poll() is None, log_path.read_text()
                    if value := predicate():
                        return value
                    time.sleep(0.05)
                inputs = (root / "input").read_bytes() if (root / "input").exists() else b""
                raise AssertionError(f"timed out: {description}\nstate={state()!r}\n"
                                     f"input={inputs!r}\n{log_path.read_text()}")

            def command(*args):
                return subprocess.check_output(args, env=env, timeout=10)

            def key(symbol, *modifiers):
                args = ["wtype"]
                for modifier in modifiers:
                    args += ["-M", modifier]
                # wtype -k uses case-insensitive keysym lookup; literal text
                # preserves uppercase shortcut symbols such as Ctrl+Shift+V.
                args += [symbol] if len(symbol) == 1 else ["-k", symbol]
                for modifier in reversed(modifiers):
                    args += ["-m", modifier]
                command(*args)

            def state():
                path = root / "state.json"
                return json.loads(path.read_text()) if path.exists() else None

            def has_input(expected):
                path = root / "input"
                return path.exists() and expected in path.read_bytes()

            try:
                socket = until(lambda: next((p for p in root.glob("wayland-*")
                                             if p.is_socket()), None), "Wayland socket")
                env["WAYLAND_DISPLAY"] = socket.name
                until(lambda: b"HEADLESS-1" in command("wlr-randr"), "headless output")
                # Exercise the actual default terminal command, not a test replacement.
                key("Return", "logo")
                initial = until(state, "st shell on a PTY")
                assert initial["term"] == "st-256color", initial
                assert initial["display"] is None, initial
                assert initial["colors"] == 256, initial
                until(lambda: "HEADLESS-1 title st-wayland-test" in status_path.read_text(),
                      "native xdg-shell window")

                def rendered():
                    shot = root / "shot.png"
                    command("grim", "-o", "HEADLESS-1", str(shot))
                    with Image.open(shot) as image:
                        colors = image.convert("RGB").getcolors(image.width * image.height)
                    palette = dict((color, count) for count, color in colors)
                    return palette.get((17, 34, 51), 0) > 10000 and (255, 255, 255) in palette

                until(rendered, "st text and truecolor background")
                with Image.open(root / "shot.png") as image:
                    pixels = set(image.convert("RGB").get_flattened_data())
                configured = json.loads(env["ST_TEST_COLORS"])
                for group in ("normal", "bright"):
                    for color in configured[group].values():
                        assert tuple(bytes.fromhex(color.removeprefix("#"))) in pixels, color
                command("wtype", "Wayland-UTF8-é")
                until(lambda: has_input("Wayland-UTF8-é".encode()), "UTF-8 keyboard input")
                key("c", "ctrl")
                until(lambda: has_input(b"\x03"), "Ctrl+C input")
                # Ctrl+B/F belong to the shell, not the fork author's scroll bindings.
                key("b", "ctrl")
                key("f", "ctrl")
                until(lambda: has_input(b"\x02\x06"), "readline control keys")
                command("wl-copy", "--", "Wayland clipboard é")
                until(lambda: command("wl-paste", "--no-newline") == "Wayland clipboard é".encode(),
                      "clipboard offer")
                key("V", "ctrl", "shift")
                until(lambda: has_input("Wayland clipboard é".encode()), "Wayland clipboard paste")

                def zoomed_in():
                    current = state()
                    # Hinting can keep cell width unchanged for a one-pixel
                    # zoom step; either grid dimension may shrink first.
                    return (current["columns"] < initial["columns"]
                            or current["rows"] < initial["rows"])

                def zoom_reset():
                    current = state()
                    return (current["columns"], current["rows"]) == (initial["columns"], initial["rows"])

                key("+", "ctrl", "shift")
                until(zoomed_in, "Ctrl+Shift++ zoom in")
                key("0", "ctrl", "shift")
                until(zoom_reset, "Ctrl+Shift+0 zoom reset")
                # US keyboards produce '+' from Shift+=; cover this binding too.
                key("=", "ctrl", "shift")
                until(zoomed_in, "Ctrl+Shift+= zoom in")
                key("_", "ctrl", "shift")
                until(zoom_reset, "Ctrl+Shift+- zoom out")

                key("f", "logo", "shift")
                until(lambda: state()["columns"] > initial["columns"], "fullscreen PTY resize")
                key("f", "logo", "shift")
                until(lambda: state()["columns"] == initial["columns"], "restore PTY size")
                command("wlr-randr", "--output", "HEADLESS-1", "--scale", "2")
                until(lambda: state()["columns"] < initial["columns"], "HiDPI PTY resize")
                until(rendered, "HiDPI rendering")
                key("w", "logo")
                until(lambda: [line for line in status_path.read_text().splitlines()
                               if line.startswith("HEADLESS-1 title ")][-1]
                      == "HEADLESS-1 title ", "close st")
                print("st-wayland: shortcut, rendering, UTF-8, clipboard, zoom, resize and HiDPI passed")
            finally:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)


if __name__ == "__main__":
    if sys.argv[1] == "--observe":
        observe()
    else:
        run(*sys.argv[1:])
