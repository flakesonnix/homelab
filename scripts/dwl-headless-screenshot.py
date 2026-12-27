#!/usr/bin/env python3
"""Reproduce the README dwl-scroll workspace screenshot fully headless.

Boots the real dwl-scroll binary on wlroots' headless backend (pixman
renderer, private XDG_RUNTIME_DIR — no physical session, output or GPU),
types the same commands into st / Emacs that the live shot used
(hyfetch in st, `M-x compile` of the l example in Emacs), shrinks the
st font, then captures the HEADLESS-1 output with grim.

Usage:
  nix build .#packages.x86_64-linux.dwl-scroll
  scripts/dwl-headless-screenshot.py <dwl-scroll-store-path> [out.png]

Overrides: LANG_DIR (l checkout, default ~/Documents/recreational/lang),
EXAMPLE (default examples/fibonacci.l), WIDTHxHEIGHT via HEADLESS_MODE
(default 1920x1080, best effort via wlr-randr).
"""

import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    dwl = Path(sys.argv[1]) / "bin" / "dwl-scroll"
    out = Path(sys.argv[2] if len(sys.argv) > 2 else "dwl-workspace-headless.png").resolve()
    lang = Path(os.environ.get("LANG_DIR", Path.home() / "Documents/recreational/lang"))
    example = os.environ.get("EXAMPLE", "examples/fibonacci.l")
    mode = os.environ.get("HEADLESS_MODE", "1920x1080")

    root = Path(tempfile.mkdtemp(prefix="dwl-shot-"))
    env = os.environ.copy()
    for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "DBUS_SESSION_BUS_ADDRESS"):
        env.pop(key, None)
    env.update(
        XDG_RUNTIME_DIR=str(root),
        WLR_BACKENDS="headless",
        WLR_HEADLESS_OUTPUTS="1",
        WLR_RENDERER="pixman",
    )

    def home_path(p):
        # Shell path relative to $HOME when possible; absolute otherwise
        # (relative_to() raises ValueError for paths outside $HOME).
        try:
            return "~/" + str(p.relative_to(Path.home()))
        except ValueError:
            return str(p)

    def cmd(*args):
        return subprocess.check_output(args, env=env, text=True, stderr=subprocess.STDOUT)

    def keysym(*mods, symbol):
        args = ["wtype"]
        for mod in mods:
            args += ["-M", mod]
        args += ["-k", symbol]
        for mod in reversed(mods):
            args += ["-m", mod]
        cmd(*args)

    def type_text(text):
        cmd("wtype", text)

    def enter():
        cmd("wtype", "-k", "Return")

    log = (root / "compositor.log").open("w")
    comp = subprocess.Popen([str(dwl)], env=env, stdout=log, stderr=log)
    st = emacs = None
    try:
        deadline = time.monotonic() + 15
        socket = None
        while time.monotonic() < deadline:
            socket = next((p for p in root.glob("wayland-*") if p.is_socket()), None)
            if socket:
                break
            if comp.poll() is not None:
                raise RuntimeError(f"dwl-scroll exited early:\n{log.read_text()}")
            time.sleep(0.1)
        if not socket:
            raise RuntimeError("no Wayland socket appeared")
        env["WAYLAND_DISPLAY"] = socket.name

        try:
            cmd("wlr-randr", "--output", "HEADLESS-1", "--mode", mode)
        except subprocess.CalledProcessError:
            pass  # keep backend default size

        st_path = shutil.which("st")
        if not st_path:
            raise RuntimeError("st not found in PATH")
        st = subprocess.Popen([st_path], env=env, cwd=lang)
        time.sleep(2.5)

        type_text("clear")
        enter()
        time.sleep(0.8)
        type_text("nix shell nixpkgs#hyfetch nixpkgs#fastfetch -c hyfetch -p transgender -b fastfetch")
        enter()
        time.sleep(9)

        type_text(f"emacs {home_path(lang)}/{example} --eval '(c-mode)' >/dev/null 2>&1 &")
        enter()
        time.sleep(6)

        # Emacs: M-x compile, replace the default command, run it.
        keysym("alt", symbol="x")
        time.sleep(0.8)
        type_text("compile")
        enter()
        time.sleep(1.2)
        keysym("ctrl", symbol="a")
        keysym("ctrl", symbol="k")
        type_text(f"cd {home_path(lang)} && ./build/l run {example} --manifest examples/package.json")
        enter()
        time.sleep(3)

        # Columns to ~0.45 each: config.h binds scrollwidth to bracketleft/right
        # (-0.05 per press; the typed p53 config uses super+minus instead).
        keysym("logo", symbol="l")
        time.sleep(1)
        keysym("logo", symbol="bracketleft")
        keysym("logo", symbol="bracketleft")
        time.sleep(0.6)
        keysym("logo", symbol="h")
        time.sleep(0.8)
        keysym("logo", symbol="bracketleft")
        keysym("logo", symbol="bracketleft")
        time.sleep(0.8)

        # Smaller st font so hyfetch fits the column without wrap garble.
        for _ in range(6):
            keysym("ctrl", "shift", symbol="minus")
            time.sleep(0.3)
        time.sleep(1)

        cmd("grim", "-o", "HEADLESS-1", str(out))
        print(f"wrote {out} ({out.stat().st_size} bytes)")
        return 0
    finally:
        # No pkill: it could kill a user's real Emacs session. The
        # headless dwl session (and its child Emacs) dies with comp.
        for proc in (st, comp):
            if proc and proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
        shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
