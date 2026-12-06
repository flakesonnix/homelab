"""Verify opt-in borderless rules and fullscreen restoration on a private output."""
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time

from PIL import Image


def run(package):
    with tempfile.TemporaryDirectory(prefix="dwl-borderless-") as directory:
        root = Path(directory)
        env = os.environ.copy()
        for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "XDG_ACTIVATION_TOKEN", "DBUS_SESSION_BUS_ADDRESS"):
            env.pop(key, None)
        env.update(XDG_RUNTIME_DIR=directory, WLR_BACKENDS="headless",
                   WLR_HEADLESS_OUTPUTS="1", WLR_RENDERER="pixman")
        with (root / "compositor.log").open("w+") as log:
            compositor = subprocess.Popen([str(Path(package) / "bin/dwl-scroll")],
                                          env=env, stdout=log, stderr=log)
            client = None
            try:
                def until(predicate, description):
                    deadline = time.monotonic() + 15
                    while time.monotonic() < deadline:
                        assert compositor.poll() is None, "test compositor exited"
                        result = predicate()
                        if result:
                            return result
                        time.sleep(0.05)
                    raise AssertionError("timed out: " + description)

                display = until(lambda: next((path for path in root.glob("wayland-*")
                                              if stat.S_ISSOCK(path.stat().st_mode)), None),
                                "Wayland socket")
                env["WAYLAND_DISPLAY"] = display.name

                def capture():
                    shot = root / "shot.png"
                    subprocess.run(["grim", str(shot)], env=env, check=True,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    with Image.open(shot) as image:
                        rgb = image.convert("RGB")
                    mask = Image.new("1", rgb.size)
                    mask.putdata([pixel == (170, 0, 0) for pixel in rgb.getdata()])
                    return rgb, mask.getbbox()

                def window_bounds():
                    image, bounds = capture()
                    return (image, bounds) if bounds else None

                def fullscreen():
                    subprocess.run(["wtype", "-M", "logo", "-M", "shift", "-k", "f",
                                    "-m", "shift", "-m", "logo"], env=env, check=True)

                sizes = []
                for app_id, title, outside in (
                        ("dwl-borderless-test", "Borderless calculator", (17, 34, 51)),
                        ("dwl-borderless-test", "Ordinary dialog", (68, 85, 102)),
                        ("dwl-bordered-test", "Ordinary window", (68, 85, 102))):
                    client = subprocess.Popen([
                        "foot", "--config=/dev/null", "--app-id=" + app_id,
                        "--title=" + title,
                        "--window-size-pixels=320x240", "--override=colors-dark.background=aa0000",
                        "--override=colors-light.background=aa0000", "sleep", "120",
                    ], env=env, stdout=log, stderr=log)
                    image, bounds = until(window_bounds, app_id)
                    original_size = (bounds[2] - bounds[0], bounds[3] - bounds[1])
                    sizes.append(original_size)
                    assert original_size[0] < image.width // 2, "rule did not make the client float"

                    def check_border(image, bounds):
                        x0, y0, x1, y1 = bounds
                        points = [(x1, (y0 + y1) // 2), ((x0 + x1) // 2, y1)]
                        for x, y in points:
                            assert x < image.width and y < image.height
                            assert image.getpixel((x, y)) == outside, (app_id, (x, y), image.getpixel((x, y)), outside)

                    check_border(image, bounds)
                    fullscreen()
                    until(lambda: (lambda shot: shot[1] == (0, 0, shot[0].width, shot[0].height))(capture()),
                          "enter fullscreen")
                    fullscreen()

                    def restored():
                        image, bounds = capture()
                        if not bounds or (bounds[2] - bounds[0], bounds[3] - bounds[1]) != original_size:
                            return None
                        return image, bounds

                    check_border(*until(restored, "restore floating size"))
                    client.terminate()
                    client.wait(timeout=5)
                    client = None
                    until(lambda: capture()[1] is None, "close test client")
                assert len(set(sizes)) == 1, ("border rule changed client content size", sizes)
                print("borderless rules: floating, unchanged default borders and fullscreen restoration passed")
            except BaseException:
                log.flush()
                log.seek(0)
                print(log.read(), file=sys.stderr)
                raise
            finally:
                if client is not None and client.poll() is None:
                    client.terminate()
                    client.wait(timeout=5)
                compositor.terminate()
                compositor.wait(timeout=5)


if __name__ == "__main__":
    run(sys.argv[1])
