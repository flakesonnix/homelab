#!/usr/bin/env python3
"""meow — homelab launcher + status for lucy's NixOS homelab.

Launcher subcommands delegate to the existing flake apps
(flake/apps.nix) instead of duplicating their logic; `status`
probes TCP reachability of the known hosts/VMs using only the
standard library. Deploy targets are only p53/mireo (the sole
deploy-rs nodes in flake/deploy.nix); nyagate is status/ssh only.

Run with no subcommand on a TTY, `meow` opens a small curses TUI
(status table + action menu); without a TTY it prints the table.
`generations` lists NixOS generations, `rollback [GEN]` switches
back to the previous (or a specific) generation.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import socket
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Callable

# Connector: (address, port, timeout) -> latency in ms, raises OSError.
Connect = Callable[[str, int, float], int]


@dataclass(frozen=True)
class Probe:
    port: int
    label: str


@dataclass(frozen=True)
class Host:
    name: str
    address: str
    role: str
    probes: tuple[Probe, ...] = ()
    ssh_host: str | None = None  # defaults to address
    ssh_user: str = "lucy"

    @property
    def target(self) -> str:
        return self.ssh_host or self.address


HOSTS: tuple[Host, ...] = (
    Host(
        "p53",
        "127.0.0.1",
        "ThinkPad P53 workstation",
        (Probe(22, "ssh"),),
    ),
    Host(
        "mireo",
        "10.8.0.1",
        "server/router (LAN gateway)",
        (Probe(22, "ssh"), Probe(80, "http/caddy")),
    ),
    Host(
        "nyagate",
        "188.220.148.24",
        "remote server (QEMU VM)",
        (Probe(22, "ssh"),),
        ssh_host="db210.org",
    ),
    Host(
        "grafana",
        "10.8.0.2",
        "mireo VM: grafana",
        (Probe(22, "ssh"), Probe(3000, "grafana")),
    ),
    Host(
        "network-services",
        "10.8.0.3",
        "mireo VM: network services",
        (Probe(22, "ssh"),),
    ),
    Host(
        "cups",
        "10.8.0.6",
        "mireo VM: printing (IPP)",
        (Probe(22, "ssh"), Probe(631, "cups/ipp")),
    ),
    Host(
        "sshkeys",
        "10.8.0.7",
        "mireo VM: ssh keys",
        (Probe(22, "ssh"),),
    ),
    Host(
        "aptcache",
        "10.8.0.8",
        "mireo VM: apt cache",
        (Probe(22, "ssh"),),
    ),
)
HOSTS_BY_NAME = {host.name: host for host in HOSTS}


@dataclass(frozen=True)
class ProbeResult:
    host: str
    address: str
    label: str
    port: int
    ok: bool
    latency_ms: int | None
    error: str = ""

    def to_dict(self) -> dict:
        return {
            "host": self.host,
            "address": self.address,
            "service": self.label,
            "port": self.port,
            "ok": self.ok,
            "latency_ms": self.latency_ms,
            "error": self.error or None,
        }


def default_connect(address: str, port: int, timeout: float) -> int:
    start = time.perf_counter()
    with socket.create_connection((address, port), timeout=timeout):
        pass
    return int((time.perf_counter() - start) * 1000)


def probe_one(
    host: Host, probe: Probe, timeout: float, connect: Connect
) -> ProbeResult:
    try:
        latency = connect(host.address, probe.port, timeout)
    except OSError as exc:
        return ProbeResult(host.name, host.address, probe.label, probe.port, False, None, str(exc))
    return ProbeResult(host.name, host.address, probe.label, probe.port, True, latency)


def collect_status(
    hosts: tuple[Host, ...], timeout: float = 1.0, connect: Connect = default_connect
) -> list[ProbeResult]:
    jobs = [(host, probe) for host in hosts for probe in host.probes]
    if not jobs:
        return []
    with ThreadPoolExecutor(max_workers=min(16, len(jobs))) as pool:
        return list(pool.map(lambda job: probe_one(*job, timeout, connect), jobs))


def format_table(results: list[ProbeResult]) -> str:
    headers = ("HOST", "ADDRESS", "SERVICE", "PORT", "RESULT", "LATENCY")
    rows = [
        (
            r.host,
            r.address,
            r.label,
            str(r.port),
            "ok" if r.ok else "down",
            f"{r.latency_ms}ms" if r.ok and r.latency_ms is not None else "-",
        )
        for r in results
    ]
    widths = [
        max(len(headers[i]), *(len(row[i]) for row in rows)) if rows else len(headers[i])
        for i in range(len(headers))
    ]

    def line(cells: tuple[str, ...]) -> str:
        return "  ".join(cell.ljust(widths[i]) for i, cell in enumerate(cells)).rstrip()

    return "\n".join([line(headers), *map(line, rows)])


def flake_ref(flake: str, name: str) -> str:
    return f"{flake}#{name}"


def launcher_commands(args: argparse.Namespace) -> list[list[str]]:
    """Map a parsed launcher subcommand to the flake command(s) it runs."""
    flake = args.flake or "."
    cmd = args.command
    if cmd == "rebuild":
        return [["nix", "run", flake_ref(flake, "rebuild")]]
    if cmd == "deploy":
        targets = ["p53", "mireo"] if args.target == "all" else [args.target]
        return [["nix", "run", flake_ref(flake, f"deploy-{target}")] for target in targets]
    if cmd == "check":
        app = {"light": "check-light", "full": "check-full"}.get(args.kind, "check")
        return [["nix", "run", flake_ref(flake, app)]]
    if cmd == "update":
        return [["nix", "run", flake_ref(flake, "update")]]
    if cmd == "menu":
        return [["nix", "run", flake_ref(flake, "menu")]]
    if cmd == "topology":
        # topology is a package, not an app (same as in the fzf menu).
        return [["nix", "build", flake_ref(flake, "topology")]]
    if cmd == "sops":
        return [["nix", "run", flake_ref(flake, "setup-sops"), args.host]]
    if cmd == "run":
        argv = ["nix", "run", flake_ref(flake, args.app)]
        if args.args:
            argv += ["--", *args.args]
        return [argv]
    if cmd == "ssh":
        host = HOSTS_BY_NAME[args.host]
        user = args.user or host.ssh_user
        return [["ssh", f"{user}@{host.target}", *args.args]]
    raise ValueError(f"not a launcher command: {cmd}")


# --- NixOS generations / rollback ----------------------------------------

PROFILE_DIR = "/nix/var/nix/profiles"


@dataclass(frozen=True)
class Generation:
    number: int
    path: str  # resolved store path of this generation's toplevel
    link: str  # profile link, e.g. .../system-42-link
    current: bool
    created: float | None

    def to_dict(self) -> dict:
        return {
            "number": self.number,
            "path": self.path,
            "current": self.current,
            "created": (
                time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(self.created)) if self.created else None
            ),
        }


def list_generations(profile_dir: str = PROFILE_DIR) -> list[Generation]:
    try:
        names = os.listdir(profile_dir)
    except FileNotFoundError:
        return []
    current_path = os.path.realpath(os.path.join(profile_dir, "system"))
    gens = []
    for name in names:
        match = re.fullmatch(r"system-(\d+)-link", name)
        if not match:
            continue
        link = os.path.join(profile_dir, name)
        path = os.path.realpath(link)
        try:
            created = os.lstat(link).st_mtime
        except OSError:
            created = None
        gens.append(Generation(int(match.group(1)), path, link, path == current_path, created))
    return sorted(gens, key=lambda g: g.number)


def find_rollback_target(gens: list[Generation], number: int | None = None) -> Generation:
    if number is not None:
        for gen in gens:
            if gen.number == number:
                return gen
        raise ValueError(f"generation {number} not found")
    current = next((gen for gen in gens if gen.current), None)
    if current is None:
        raise ValueError("no current generation found")
    previous = [gen for gen in gens if gen.number < current.number]
    if not previous:
        raise ValueError(f"no previous generation before {current.number}")
    return max(previous, key=lambda gen: gen.number)


def rollback_command(target: Generation, euid: int | None = None) -> list[str]:
    argv = [os.path.join(target.link, "bin", "switch-to-configuration"), "switch"]
    if euid is None:
        euid = os.geteuid() if hasattr(os, "geteuid") else 0
    return argv if euid == 0 else ["sudo", *argv]


def format_generations(gens: list[Generation]) -> str:
    if not gens:
        return "(no generations found)"
    lines = ["GEN  DATE             PATH"]
    for gen in gens:
        date = time.strftime("%Y-%m-%d %H:%M", time.localtime(gen.created)) if gen.created else "-"
        lines.append(f"{'*' if gen.current else ' '}{gen.number:<5} {date:<16} {gen.path}")
    return "\n".join(lines)


# --- TUI (curses, stdlib only) -------------------------------------------

# (label, launcher_commands spec, needs_confirmation) — the TUI action menu.
TUI_ACTION_SPECS: tuple[tuple[str, dict, bool], ...] = (
    ("Rebuild p53 (nh)", {"command": "rebuild"}, False),
    ("Deploy p53", {"command": "deploy", "target": "p53"}, False),
    ("Deploy mireo", {"command": "deploy", "target": "mireo"}, False),
    ("Deploy all (p53 + mireo)", {"command": "deploy", "target": "all"}, False),
    ("Check light", {"command": "check", "kind": "light"}, False),
    ("Check full", {"command": "check", "kind": "full"}, False),
    ("Update flake inputs", {"command": "update"}, False),
    ("Build topology SVGs", {"command": "topology"}, False),
    ("SSH nyagate", {"command": "ssh", "host": "nyagate", "user": None, "args": []}, False),
    ("Rollback to previous generation", {"command": "rollback"}, True),
)


def _self_cmd() -> str:
    """Path to the meow wrapper binary (sys.argv[0] is share/meow/meow.py)."""
    script = os.path.abspath(sys.argv[0]) if sys.argv and sys.argv[0] else ""
    wrapper = os.path.normpath(os.path.join(os.path.dirname(script), "..", "..", "bin", "meow"))
    return wrapper if os.path.exists(wrapper) else (script or "meow")


def tui_actions(
    flake: str, meow_cmd: str | None = None
) -> list[tuple[str, list[list[str]], bool]]:
    actions = []
    for label, spec, confirm in TUI_ACTION_SPECS:
        if spec.get("command") == "rollback":
            # Resolve the target generation fresh in the nested call.
            commands = [[meow_cmd or _self_cmd(), "rollback"]]
        else:
            commands = launcher_commands(argparse.Namespace(flake=flake, **spec))
        actions.append((label, commands, confirm))
    return actions


TIMEOUT_CHOICES = (0.5, 1.0, 2.0, 5.0)
REFRESH_CHOICES = (0, 5, 15, 30)  # seconds between probes, 0 = off
FILTER_CHOICES = ("all", "hosts", "vms", "mireo-lan")
HOST_GROUPS = {
    "hosts": frozenset({"p53", "mireo", "nyagate"}),
    "vms": frozenset({"grafana", "network-services", "cups", "sshkeys", "aptcache"}),
    "mireo-lan": frozenset(
        {"mireo", "grafana", "network-services", "cups", "sshkeys", "aptcache"}
    ),
}


@dataclass(frozen=True)
class TuiOptions:
    timeout_idx: int = 1
    refresh_idx: int = 0
    filter_idx: int = 0
    color: bool = True

    @property
    def timeout(self) -> float:
        return TIMEOUT_CHOICES[self.timeout_idx]

    @property
    def refresh_seconds(self) -> int:
        return REFRESH_CHOICES[self.refresh_idx]

    @property
    def host_filter(self) -> str:
        return FILTER_CHOICES[self.filter_idx]


def filtered_hosts(options: TuiOptions) -> tuple[Host, ...]:
    group = HOST_GROUPS.get(options.host_filter)
    return HOSTS if group is None else tuple(host for host in HOSTS if host.name in group)


def apply_option_delta(options: TuiOptions, idx: int, delta: int) -> TuiOptions:
    if delta == 0:
        return options
    if idx == 0:
        return replace(
            options, timeout_idx=(options.timeout_idx + delta) % len(TIMEOUT_CHOICES)
        )
    if idx == 1:
        return replace(
            options, refresh_idx=(options.refresh_idx + delta) % len(REFRESH_CHOICES)
        )
    if idx == 2:
        return replace(
            options, filter_idx=(options.filter_idx + delta) % len(FILTER_CHOICES)
        )
    if idx == 3:
        return replace(options, color=not options.color)
    return options


def option_rows(options: TuiOptions) -> list[tuple[str, str]]:
    refresh = "off" if options.refresh_seconds == 0 else f"{options.refresh_seconds}s"
    return [
        ("Probe timeout", f"{options.timeout}s"),
        ("Auto-refresh", refresh),
        ("Host filter", options.host_filter),
        ("Color", "on" if options.color else "off"),
    ]


def handle_key(key: int, selected: int, count: int) -> tuple[str | None, int]:
    """Map a curses key code to (action, selected); action: quit|refresh|run|options."""
    import curses

    if key in (ord("q"), 27, 3):  # q, Esc, Ctrl-C
        return "quit", selected
    if count <= 0:
        return None, selected
    if key == ord("r"):
        return "refresh", selected
    if key == ord("o"):
        return "options", selected
    if key in (curses.KEY_UP, ord("k")):
        return None, (selected - 1) % count
    if key in (curses.KEY_DOWN, ord("j")):
        return None, (selected + 1) % count
    if key in (10, 13, curses.KEY_ENTER):
        return "run", selected
    if ord("1") <= key <= ord("9") and key - ord("1") < count:
        return "run", key - ord("1")
    return None, selected


def handle_option_key(key: int, selected: int, count: int) -> tuple[str | None, int, int]:
    """Options-mode keys -> (action:'done'|None, selected, delta)."""
    import curses

    if key in (10, 13, curses.KEY_ENTER, 27, ord("o"), ord("q")):
        return "done", selected, 0
    if count <= 0:
        return None, selected, 0
    if key in (curses.KEY_UP, ord("k")):
        return None, (selected - 1) % count, 0
    if key in (curses.KEY_DOWN, ord("j")):
        return None, (selected + 1) % count, 0
    if key in (curses.KEY_LEFT, ord("h"), ord("-")):
        return None, selected, -1
    if key in (curses.KEY_RIGHT, ord("l"), ord("+")):
        return None, selected, 1
    return None, selected, 0


def _status_fallback(timeout: float, connect: Connect) -> int:
    results = collect_status(HOSTS, timeout=timeout, connect=connect)
    print(format_table(results))
    return 0 if all(r.ok for r in results) else 1


def run_tui(flake: str = ".", timeout: float = 1.0, connect: Connect = default_connect) -> int:
    try:
        import curses
    except ImportError:
        return _status_fallback(timeout, connect)
    actions = tui_actions(flake)

    def loop(stdscr) -> None:
        colors_ready = False
        if curses.has_colors():
            curses.start_color()
            try:
                curses.use_default_colors()
            except curses.error:
                pass
            curses.init_pair(1, curses.COLOR_RED, -1)
            curses.init_pair(2, curses.COLOR_CYAN, -1)
            colors_ready = True
        try:
            curses.curs_set(0)
        except curses.error:
            pass
        stdscr.keypad(True)

        def draw(results, selected, message, mode, opt_selected, options):
            stdscr.erase()
            height, width = stdscr.getmaxyx()

            def put(y, x, text, attr=0):
                if 0 <= y < height and width > x + 1:
                    try:
                        stdscr.addnstr(y, x, text, width - x - 1, attr)
                    except curses.error:
                        pass

            if options.color and colors_ready:
                head_attr = curses.color_pair(2) | curses.A_BOLD
                down_attr = curses.color_pair(1)
            else:
                head_attr = curses.A_BOLD
                down_attr = curses.A_NORMAL
            put(0, 0, f"meow - homelab   {time.strftime('%H:%M:%S')}   flake: {flake}", head_attr)
            if height < 14 or width < 50:
                put(2, 0, "terminal too small - please resize")
                stdscr.refresh()
                return
            y = 2
            if results is None:
                put(y, 0, "probing hosts...")
                y += 2
            else:
                for i, line in enumerate(format_table(results).splitlines()):
                    put(y + i, 0, line, head_attr if i == 0 else down_attr if "down" in line else 0)
                y += len(results) + 3
            if mode == "options":
                put(y, 0, "options:", head_attr)
                for i, (label, value) in enumerate(option_rows(options)):
                    marker = ">" if i == opt_selected else " "
                    put(
                        y + 1 + i,
                        0,
                        f"{marker} {label:<16} {value}",
                        curses.A_REVERSE if i == opt_selected else 0,
                    )
                footer = "[up/dn] move  [left/right] change  [enter] done"
            else:
                put(y, 0, "actions:", head_attr)
                for i, (label, _commands, _confirm) in enumerate(actions):
                    marker = ">" if i == selected else " "
                    put(y + 1 + i, 0, f"{marker} {i + 1}. {label}", curses.A_REVERSE if i == selected else 0)
                footer = "[up/dn] move  [enter] run  [1-9] run now  [o] options  [r] refresh  [q] quit"
            put(height - 2, 0, message)
            put(height - 1, 0, footer, head_attr)
            stdscr.refresh()

        def suspend_run(commands):
            curses.def_prog_mode()
            curses.endwin()  # Python curses has no end_prog_mode()
            rc = 0
            try:
                for argv in commands:
                    print(f"\n$ {shlex.join(argv)}\n", flush=True)
                    try:
                        # cwd=flake dir: deploy/rebuild apps expect the repo root
                        rc = subprocess.run(argv, cwd=flake_cwd(flake)).returncode  # noqa: S603
                    except FileNotFoundError:
                        print(f"meow: command not found: {argv[0]}", file=sys.stderr)
                        rc = 127
                    if rc != 0:
                        break
            finally:
                curses.reset_prog_mode()
                stdscr.refresh()
            return rc

        selected = 0
        pending = None  # index of a confirm-required action awaiting 'y'
        mode = "main"  # "main" (actions) | "options"
        opt_selected = 0
        options = TuiOptions()
        results = None
        note = ""
        message = "starting..."
        while True:
            draw(results, selected, message, mode, opt_selected, options)
            if results is None:
                results = collect_status(
                    filtered_hosts(options), timeout=options.timeout, connect=connect
                )
                ok = sum(r.ok for r in results)
                message = f"{ok}/{len(results)} probes ok" + (f" - {note}" if note else "")
                continue
            interval = options.refresh_seconds
            stdscr.timeout(interval * 1000 if interval > 0 else -1)
            try:
                key = stdscr.getch()
            except KeyboardInterrupt:
                break
            if key == -1:  # auto-refresh tick (getch timeout)
                if pending is None and mode == "main":
                    results = None
                    message = "probing hosts..."
                continue
            if pending is not None:
                label, commands, _confirm = actions[pending]
                pending = None
                if key == ord("y"):
                    rc = suspend_run(commands)
                    note = f"last: {label} -> exit {rc}"
                    results = None
                    message = f"{note} - re-probing..."
                else:
                    message = f"cancelled: {label}"
                continue
            if mode == "options":
                oaction, opt_selected, delta = handle_option_key(
                    key, opt_selected, len(option_rows(options))
                )
                if oaction == "done":
                    mode = "main"
                    message = "options applied"
                elif delta != 0:
                    options = apply_option_delta(options, opt_selected, delta)
                    if opt_selected in (0, 2):  # timeout / filter affect probing
                        results = None
                        message = "probing hosts..."
                continue
            action, selected = handle_key(key, selected, len(actions))
            if action == "quit":
                break
            if action == "refresh":
                results = None
                message = "probing hosts..."
            elif action == "options":
                mode = "options"
            elif action == "run":
                label, commands, confirm = actions[selected]
                if confirm:
                    pending = selected
                    message = f"Really run '{label}'? press y to confirm, any other key cancels"
                else:
                    rc = suspend_run(commands)
                    note = f"last: {label} -> exit {rc}"
                    results = None
                    message = f"{note} - re-probing..."

    try:
        curses.wrapper(loop)
    except (curses.error, KeyboardInterrupt):
        return _status_fallback(timeout, connect)
    return 0


def _is_dotfiles_root(path: Path) -> bool:
    # .git distinguishes the real checkout from flakes that merely
    # happen to sit in a parent directory (e.g. leftover test dirs).
    return (
        (path / "flake.nix").is_file()
        and (path / "justfile").is_file()
        and (path / ".git").exists()
    )


def find_dotfiles_root(start: Path) -> Path | None:
    for parent in (start, *start.parents):
        if _is_dotfiles_root(parent):
            return parent
    return None


def resolve_flake(flake: str | None, cwd: Path | None = None) -> str:
    """Flake ref independent of the caller's directory.

    Priority: explicit --flake (except ".") > $MEOW_FLAKE > dotfiles
    root found walking up from cwd > ~/Documents/dotfiles >
    ~/dotfiles > "." (previous behaviour).
    """
    if flake and flake != ".":
        return flake
    env = os.environ.get("MEOW_FLAKE")
    if env:
        return env
    root = find_dotfiles_root(cwd or Path.cwd())
    if root is not None:
        return str(root)
    for candidate in (Path.home() / "Documents" / "dotfiles", Path.home() / "dotfiles"):
        if _is_dotfiles_root(candidate):
            return str(candidate)
    return "."


def flake_cwd(flake: str) -> str | None:
    """Working directory for launcher subprocesses (local flake dirs only)."""
    return flake if Path(flake).is_dir() else None


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="meow",
        description="Homelab launcher + status. Launcher commands delegate to "
        "the flake apps; status probes host/VM TCP reachability.",
        epilog="just `meow` opens a TUI on a TTY (status table otherwise). "
        "examples: meow status | meow --dry-run deploy mireo | "
        "meow ssh nyagate | meow run check-light",
    )
    parser.add_argument(
        "--flake",
        default=None,
        help="flake reference for launcher commands (default: $MEOW_FLAKE, "
        "auto-detected dotfiles repo from any directory, else '.')",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print launcher commands instead of executing them",
    )
    sub = parser.add_subparsers(dest="command")

    p_status = sub.add_parser("status", help="probe hosts/VMs and report results")
    p_status.add_argument("--timeout", type=float, default=1.0, help="per-probe timeout in seconds")
    p_status.add_argument(
        "--host", action="append", choices=sorted(HOSTS_BY_NAME), help="only probe this host (repeatable)"
    )
    p_status.add_argument("--json", action="store_true", dest="json_output", help="emit JSON")

    p_hosts = sub.add_parser("hosts", help="list known hosts/VMs without probing")
    p_hosts.add_argument("--json", action="store_true", dest="json_output", help="emit JSON")

    sub.add_parser("rebuild", help="rebuild local p53 via nh (flake app: rebuild)")
    p_deploy = sub.add_parser("deploy", help="deploy via deploy-rs (flake apps: deploy-<host>)")
    p_deploy.add_argument("target", nargs="?", choices=["p53", "mireo", "all"], default="p53")
    p_check = sub.add_parser("check", help="run flake checks (app: check[-light|-full])")
    p_check.add_argument("kind", nargs="?", choices=["light", "full"], default=None)
    sub.add_parser("update", help="update flake inputs (flake app: update)")
    sub.add_parser("menu", help="interactive fzf launcher (flake app: menu)")
    sub.add_parser("topology", help="build topology SVGs (nix build .#topology)")
    p_sops = sub.add_parser("sops", help="generate sops-nix age key pair (flake app: setup-sops)")
    p_sops.add_argument("host", nargs="?", default="p53")
    p_run = sub.add_parser("run", help="run any flake app: meow run <app> [args...]")
    p_run.add_argument("app")
    p_run.add_argument("args", nargs=argparse.REMAINDER)
    p_ssh = sub.add_parser("ssh", help="ssh to a known host: meow ssh <host> [command...]")
    p_ssh.add_argument("host", choices=sorted(HOSTS_BY_NAME))
    p_ssh.add_argument("--user", default=None, help="ssh user (default: host's, usually 'lucy')")
    # nargs="*" (not REMAINDER) so --user stays an option; put remote
    # flags behind "--": meow ssh mireo --user root -- ls -la
    p_ssh.add_argument("args", nargs="*")
    p_gens = sub.add_parser("generations", help="list NixOS generations (rollback targets)")
    p_gens.add_argument("--json", action="store_true", dest="json_output", help="emit JSON")
    p_rollback = sub.add_parser(
        "rollback", help="switch back to the previous generation (or GEN)"
    )
    p_rollback.add_argument("generation", type=int, nargs="?", default=None, metavar="GEN")
    return parser


def run_commands(commands: list[list[str]], dry_run: bool, cwd: str | None = None) -> int:
    for argv in commands:
        if dry_run:
            print(shlex.join(argv))
            continue
        try:
            result = subprocess.run(argv, cwd=cwd)  # noqa: S603 - argv is built by launcher_commands
        except FileNotFoundError:
            print(f"meow: command not found: {argv[0]}", file=sys.stderr)
            return 127
        if result.returncode != 0:
            return result.returncode
    return 0


def main(
    argv: list[str] | None = None,
    connect: Connect = default_connect,
    profile_dir: str = PROFILE_DIR,
    cwd: Path | None = None,
) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    args.flake = resolve_flake(args.flake, cwd=cwd)
    if args.command is None:
        is_tty = getattr(sys.stdin, "isatty", lambda: False)() and getattr(
            sys.stdout, "isatty", lambda: False
        )()
        if is_tty and not args.dry_run:
            return run_tui(flake=args.flake, connect=connect)
        return _status_fallback(timeout=1.0, connect=connect)

    if args.command == "hosts":
        if args.json_output:
            print(
                json.dumps(
                    [
                        {
                            "name": h.name,
                            "address": h.address,
                            "role": h.role,
                            "ssh": f"{h.ssh_user}@{h.target}",
                            "probes": [{"port": p.port, "service": p.label} for p in h.probes],
                        }
                        for h in HOSTS
                    ],
                    indent=2,
                )
            )
        else:
            for host in HOSTS:
                print(f"{host.name:<18} {host.address:<16} {host.role}")
        return 0

    if args.command == "status":
        if args.timeout <= 0:
            print("meow: --timeout must be > 0", file=sys.stderr)
            return 2
        hosts = (
            tuple(HOSTS_BY_NAME[name] for name in args.host) if args.host else HOSTS
        )
        results = collect_status(hosts, timeout=args.timeout, connect=connect)
        if args.json_output:
            print(json.dumps([r.to_dict() for r in results], indent=2))
        else:
            print(format_table(results))
        return 0 if all(r.ok for r in results) else 1

    if args.command == "generations":
        gens = list_generations(profile_dir)
        if args.json_output:
            print(json.dumps([gen.to_dict() for gen in gens], indent=2))
        else:
            print(format_generations(gens))
        return 0

    if args.command == "rollback":
        gens = list_generations(profile_dir)
        try:
            target = find_rollback_target(gens, args.generation)
        except ValueError as exc:
            print(f"meow: {exc}", file=sys.stderr)
            return 1
        return run_commands([rollback_command(target)], dry_run=args.dry_run)

    return run_commands(
        launcher_commands(args), dry_run=args.dry_run, cwd=flake_cwd(args.flake)
    )


if __name__ == "__main__":
    sys.exit(main())
