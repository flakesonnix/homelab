import contextlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    import curses
except ImportError:  # pragma: no cover - non-Unix python
    curses = None

spec = importlib.util.spec_from_file_location("meow", sys.argv.pop(1))
mod = importlib.util.module_from_spec(spec)
sys.modules["meow"] = mod  # dataclasses resolves annotations via sys.modules
spec.loader.exec_module(mod)


def fake_connect(down_ports):
    def connect(address, port, timeout):
        assert timeout > 0
        if port in down_ports:
            raise ConnectionRefusedError(f"refused {address}:{port}")
        return 7

    return connect


class InventoryTest(unittest.TestCase):
    def test_hosts_unique_and_complete(self):
        names = [h.name for h in mod.HOSTS]
        self.assertEqual(len(names), len(set(names)))
        for expected in ("p53", "mireo", "nyagate", "grafana", "network-services", "cups", "sshkeys", "aptcache"):
            self.assertIn(expected, names)
        for host in mod.HOSTS:
            self.assertTrue(host.address)
            self.assertTrue(host.probes)

    def test_nyagate_ssh_uses_hostname(self):
        self.assertEqual(mod.HOSTS_BY_NAME["nyagate"].target, "db210.org")
        self.assertEqual(mod.HOSTS_BY_NAME["mireo"].target, "10.8.0.1")


class StatusTest(unittest.TestCase):
    def test_collect_status_order_and_results(self):
        cups = (mod.HOSTS_BY_NAME["cups"],)
        results = mod.collect_status(cups, timeout=0.5, connect=fake_connect({631}))
        self.assertEqual([(r.port, r.ok, r.latency_ms) for r in results], [(22, True, 7), (631, False, None)])
        self.assertIn("631", results[1].error)

    def test_format_table(self):
        results = mod.collect_status((mod.HOSTS_BY_NAME["cups"],), connect=fake_connect({631}))
        table = mod.format_table(results)
        self.assertIn("HOST", table)
        self.assertIn("ok", table)
        self.assertIn("down", table)
        self.assertIn("7ms", table)

    def test_main_status_exit_codes_and_json(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = mod.main(["status", "--host", "cups"], connect=fake_connect(set()))
        self.assertEqual(rc, 0)

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = mod.main(["status", "--host", "cups", "--json"], connect=fake_connect({22}))
        self.assertEqual(rc, 1)
        payload = json.loads(out.getvalue())
        self.assertEqual(len(payload), 2)
        self.assertFalse(payload[0]["ok"])

    def test_main_status_bad_timeout(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(mod.main(["status", "--timeout", "0"]), 2)


class LauncherTest(unittest.TestCase):
    def commands(self, argv):
        return mod.launcher_commands(mod.build_parser().parse_args(argv))

    def test_deploy_mapping(self):
        self.assertEqual(self.commands(["deploy", "mireo"]), [["nix", "run", ".#deploy-mireo"]])
        self.assertEqual(
            self.commands(["deploy", "all"]),
            [["nix", "run", ".#deploy-p53"], ["nix", "run", ".#deploy-mireo"]],
        )
        self.assertEqual(self.commands(["deploy"]), [["nix", "run", ".#deploy-p53"]])

    def test_check_and_topology_mapping(self):
        self.assertEqual(self.commands(["check"]), [["nix", "run", ".#check"]])
        self.assertEqual(self.commands(["check", "light"]), [["nix", "run", ".#check-light"]])
        self.assertEqual(self.commands(["check", "full"]), [["nix", "run", ".#check-full"]])
        self.assertEqual(self.commands(["topology"]), [["nix", "build", ".#topology"]])

    def test_flake_override_and_run_passthrough(self):
        self.assertEqual(
            self.commands(["--flake", "/srv/dotfiles", "rebuild"]),
            [["nix", "run", "/srv/dotfiles#rebuild"]],
        )
        self.assertEqual(
            self.commands(["run", "check-light", "--", "x"]),
            [["nix", "run", ".#check-light", "--", "x"]],
        )

    def test_ssh_mapping(self):
        self.assertEqual(self.commands(["ssh", "nyagate"]), [["ssh", "lucy@db210.org"]])
        self.assertEqual(
            self.commands(["ssh", "mireo", "--user", "root", "uptime"]),
            [["ssh", "root@10.8.0.1", "uptime"]],
        )

    def test_main_dry_run_and_hosts(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(mod.main(["--dry-run", "deploy", "mireo"]), 0)
        self.assertEqual(out.getvalue().strip(), "nix run '.#deploy-mireo'")

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(mod.main(["hosts"]), 0)
        self.assertIn("10.8.0.1", out.getvalue())
        self.assertIn("nyagate", out.getvalue())


class FlakeResolutionTest(unittest.TestCase):
    def make_repo(self, tmp):
        root = Path(tmp) / "dotfiles"
        deep = root / "sub" / "deep"
        deep.mkdir(parents=True)
        (root / ".git").mkdir()
        (root / "flake.nix").write_text("{}")
        (root / "justfile").write_text("")
        return root, deep

    def test_find_root_walks_up(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, deep = self.make_repo(tmp)
            self.assertEqual(mod.find_dotfiles_root(deep), root)
            self.assertIsNone(mod.find_dotfiles_root(Path(tmp)))

    def test_find_root_requires_both_markers(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "flake.nix").write_text("{}")
            Path(tmp, "justfile").write_text("")
            # flake.nix + justfile alone are not enough (no .git dir)
            self.assertIsNone(mod.find_dotfiles_root(Path(tmp)))

    def test_resolve_priority(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, deep = self.make_repo(tmp)
            with patch.dict(os.environ, {"MEOW_FLAKE": ""}):
                self.assertEqual(mod.resolve_flake(None, cwd=deep), str(root))
                self.assertEqual(mod.resolve_flake(".", cwd=deep), str(root))
            self.assertEqual(mod.resolve_flake("/somewhere", cwd=deep), "/somewhere")
            with patch.dict(os.environ, {"MEOW_FLAKE": "/env/path"}):
                self.assertEqual(mod.resolve_flake(None, cwd=deep), "/env/path")

    def test_resolve_home_fallback_and_dot(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp) / "home"
            repo = home / "Documents" / "dotfiles"
            repo.mkdir(parents=True)
            (repo / ".git").mkdir()
            (repo / "flake.nix").write_text("{}")
            (repo / "justfile").write_text("")
            elsewhere = Path(tmp) / "elsewhere"
            elsewhere.mkdir()
            with patch.dict(os.environ, {"MEOW_FLAKE": "", "HOME": str(home)}):
                self.assertEqual(mod.resolve_flake(None, cwd=elsewhere), str(repo))
            with patch.dict(os.environ, {"MEOW_FLAKE": "", "HOME": tmp}):
                self.assertEqual(mod.resolve_flake(None, cwd=elsewhere), ".")

    def test_flake_cwd(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(mod.flake_cwd(tmp), tmp)
            self.assertIsNone(mod.flake_cwd("github:foo/bar"))
            self.assertIsNone(mod.flake_cwd("/nonexistent-meow-dir-xyz"))

    def test_main_dry_run_resolves_from_subdir(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, deep = self.make_repo(tmp)
            out = io.StringIO()
            with patch.dict(os.environ, {"MEOW_FLAKE": ""}), contextlib.redirect_stdout(out):
                self.assertEqual(mod.main(["--dry-run", "rebuild"], cwd=deep), 0)
            self.assertEqual(out.getvalue().strip(), f"nix run '{root}#rebuild'")


class OptionsTest(unittest.TestCase):
    def test_filtered_hosts(self):
        all_hosts = mod.filtered_hosts(mod.TuiOptions())
        self.assertEqual([h.name for h in all_hosts], [h.name for h in mod.HOSTS])
        hosts_only = mod.filtered_hosts(mod.TuiOptions(filter_idx=1))
        self.assertEqual([h.name for h in hosts_only], ["p53", "mireo", "nyagate"])
        vms_only = mod.filtered_hosts(mod.TuiOptions(filter_idx=2))
        self.assertEqual(len(vms_only), 5)
        self.assertTrue(all(h.address.startswith("10.8.0.") for h in vms_only))
        lan = mod.filtered_hosts(mod.TuiOptions(filter_idx=3))
        self.assertEqual(len(lan), 6)
        self.assertIn("mireo", [h.name for h in lan])

    def test_apply_option_delta_cycles_and_toggles(self):
        opts = mod.TuiOptions()
        self.assertEqual(mod.apply_option_delta(opts, 0, 1).timeout, 2.0)
        self.assertEqual(mod.apply_option_delta(opts, 0, -1).timeout, 0.5)
        wrapped = mod.TuiOptions(timeout_idx=3)
        self.assertEqual(mod.apply_option_delta(wrapped, 0, 1).timeout, 0.5)
        self.assertEqual(mod.apply_option_delta(opts, 1, 1).refresh_seconds, 5)
        self.assertEqual(mod.apply_option_delta(opts, 2, 1).host_filter, "hosts")
        self.assertFalse(mod.apply_option_delta(opts, 3, 1).color)
        self.assertTrue(mod.apply_option_delta(opts, 3, 0).color)
        self.assertEqual(mod.apply_option_delta(opts, 9, 1), opts)

    def test_option_rows(self):
        rows = dict(mod.option_rows(mod.TuiOptions()))
        self.assertEqual(rows["Probe timeout"], "1.0s")
        self.assertEqual(rows["Auto-refresh"], "off")
        self.assertEqual(rows["Host filter"], "all")
        self.assertEqual(rows["Color"], "on")


class GenerationTest(unittest.TestCase):
    def make_profiles(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for number in (1, 2, 3):
            target = os.path.join(tmp.name, f"store-{number}")
            os.makedirs(os.path.join(target, "bin"))
            os.symlink(target, os.path.join(tmp.name, f"system-{number}-link"))
        os.symlink(os.path.join(tmp.name, "store-3"), os.path.join(tmp.name, "system"))
        return tmp.name

    def test_list_generations(self):
        gens = mod.list_generations(self.make_profiles())
        self.assertEqual([g.number for g in gens], [1, 2, 3])
        self.assertEqual([g.number for g in gens if g.current], [3])
        self.assertTrue(all(g.created for g in gens))

    def test_list_generations_missing_dir(self):
        self.assertEqual(mod.list_generations("/nonexistent-meow-profile-dir"), [])

    def test_find_rollback_target(self):
        gens = mod.list_generations(self.make_profiles())
        self.assertEqual(mod.find_rollback_target(gens).number, 2)
        self.assertEqual(mod.find_rollback_target(gens, 1).number, 1)
        with self.assertRaises(ValueError):
            mod.find_rollback_target(gens, 99)
        with self.assertRaises(ValueError):
            mod.find_rollback_target([])

    def test_rollback_command_sudo_wrapping(self):
        gens = mod.list_generations(self.make_profiles())
        target = mod.find_rollback_target(gens)
        as_root = mod.rollback_command(target, euid=0)
        self.assertTrue(as_root[0].endswith("system-2-link/bin/switch-to-configuration"))
        self.assertEqual(as_root[-1], "switch")
        self.assertEqual(mod.rollback_command(target, euid=1000), ["sudo", *as_root])

    def test_main_generations_and_rollback_dry_run(self):
        profile_dir = self.make_profiles()
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(mod.main(["generations", "--json"], profile_dir=profile_dir), 0)
        self.assertEqual([g["number"] for g in json.loads(out.getvalue())], [1, 2, 3])

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = mod.main(["--dry-run", "rollback"], profile_dir=profile_dir)
        self.assertEqual(rc, 0)
        self.assertIn("system-2-link/bin/switch-to-configuration switch", out.getvalue())

        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(
                mod.main(["--dry-run", "rollback", "99"], profile_dir=profile_dir), 1
            )


@unittest.skipIf(curses is None, "no curses module")
class TuiTest(unittest.TestCase):
    def test_tui_actions(self):
        actions = mod.tui_actions(".", meow_cmd="meow")
        by_label = {label: commands for label, commands, _confirm in actions}
        confirm = {label: needs for label, _commands, needs in actions}
        self.assertEqual(by_label["Deploy p53"], [["nix", "run", ".#deploy-p53"]])
        self.assertEqual(
            by_label["Deploy all (p53 + mireo)"],
            [["nix", "run", ".#deploy-p53"], ["nix", "run", ".#deploy-mireo"]],
        )
        self.assertEqual(by_label["SSH nyagate"], [["ssh", "lucy@db210.org"]])
        self.assertEqual(
            {label: commands for label, commands, _c in mod.tui_actions("/srv/dotfiles")}[
                "Rebuild p53 (nh)"
            ],
            [["nix", "run", "/srv/dotfiles#rebuild"]],
        )
        self.assertEqual(by_label["Rollback to previous generation"], [["meow", "rollback"]])
        self.assertTrue(confirm["Rollback to previous generation"])
        self.assertFalse(confirm["Deploy mireo"])

    def test_handle_key_navigation_wraps(self):
        self.assertEqual(mod.handle_key(curses.KEY_DOWN, 0, 3), (None, 1))
        self.assertEqual(mod.handle_key(curses.KEY_DOWN, 2, 3), (None, 0))
        self.assertEqual(mod.handle_key(curses.KEY_UP, 0, 3), (None, 2))
        self.assertEqual(mod.handle_key(ord("j"), 0, 3), (None, 1))
        self.assertEqual(mod.handle_key(ord("k"), 0, 3), (None, 2))

    def test_handle_key_actions(self):
        self.assertEqual(mod.handle_key(ord("q"), 1, 3)[0], "quit")
        self.assertEqual(mod.handle_key(27, 1, 3)[0], "quit")
        self.assertEqual(mod.handle_key(ord("r"), 1, 3), ("refresh", 1))
        self.assertEqual(mod.handle_key(ord("o"), 1, 3), ("options", 1))
        self.assertEqual(mod.handle_key(10, 2, 3), ("run", 2))
        self.assertEqual(mod.handle_key(ord("3"), 0, 3), ("run", 2))
        self.assertEqual(mod.handle_key(ord("9"), 0, 3), (None, 0))

    def test_handle_option_key(self):
        self.assertEqual(mod.handle_option_key(curses.KEY_DOWN, 0, 4), (None, 1, 0))
        self.assertEqual(mod.handle_option_key(curses.KEY_UP, 0, 4), (None, 3, 0))
        self.assertEqual(mod.handle_option_key(curses.KEY_RIGHT, 0, 4), (None, 0, 1))
        self.assertEqual(mod.handle_option_key(ord("l"), 2, 4), (None, 2, 1))
        self.assertEqual(mod.handle_option_key(ord("h"), 2, 4), (None, 2, -1))
        self.assertEqual(mod.handle_option_key(10, 1, 4)[0], "done")
        self.assertEqual(mod.handle_option_key(ord("q"), 1, 4)[0], "done")
        self.assertEqual(mod.handle_option_key(ord("o"), 1, 4)[0], "done")

    def test_main_no_args_without_tty_prints_status(self):
        out = io.StringIO()  # StringIO.isatty() is False -> no TUI in tests
        with contextlib.redirect_stdout(out):
            self.assertEqual(mod.main([], connect=fake_connect(set())), 0)
        self.assertIn("cups", out.getvalue())

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(mod.main([], connect=fake_connect({22})), 1)
        self.assertIn("down", out.getvalue())


if __name__ == "__main__":
    unittest.main(verbosity=2)
