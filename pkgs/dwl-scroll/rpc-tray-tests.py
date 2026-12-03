"""No access to the real session, configuration, or Discord."""
import importlib.util
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("rpc_tray", sys.argv.pop(1))
rpc_tray = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rpc_tray)


class PreferenceTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.env = patch.dict(os.environ, {"HOME": str(self.root), "XDG_CONFIG_HOME": str(self.root)})
        self.env.start()
        self.addCleanup(self.env.stop)
        self.preference = rpc_tray.Preference()

    def test_default_enabled(self):
        self.assertTrue(self.preference.enabled())

    def test_persistent_idempotent_toggle(self):
        self.preference.set_enabled(False)
        self.preference.set_enabled(False)
        self.assertFalse(rpc_tray.Preference().enabled())
        self.assertEqual(self.preference.marker.stat().st_mode & 0o777, 0o600)
        self.preference.set_enabled(True)
        self.preference.set_enabled(True)
        self.assertTrue(rpc_tray.Preference().enabled())

    def test_default_config_home(self):
        os.environ["XDG_CONFIG_HOME"] = ""
        self.assertEqual(
            rpc_tray.Preference().marker,
            self.root / ".config/dwl-scroll/discord-rpc-disabled",
        )

    def test_marker_symlink_is_not_followed(self):
        target = self.root / "unrelated"
        target.write_text("keep")
        self.preference.marker.parent.mkdir()
        self.preference.marker.symlink_to(target)
        self.assertFalse(self.preference.enabled())
        self.preference.set_enabled(False)
        self.preference.set_enabled(True)
        self.assertEqual(target.read_text(), "keep")
        self.assertTrue(self.preference.enabled())
        self.preference.marker.symlink_to(self.root / "missing")
        self.assertFalse(self.preference.enabled())

    def test_unreadable_preference_fails_closed(self):
        with patch.object(Path, "lstat", side_effect=PermissionError):
            self.assertFalse(self.preference.enabled())

    def test_clementine_config_is_unchanged(self):
        config = self.root / "mprisence/config.toml"
        config.parent.mkdir()
        config.write_text('allowed_players = ["player:clementine"]')
        self.preference.set_enabled(False)
        self.preference.set_enabled(True)
        self.assertEqual(config.read_text(), 'allowed_players = ["player:clementine"]')


class TrayTests(unittest.TestCase):
    def setUp(self):
        self.preference = Mock()
        self.preference.enabled.return_value = True
        self.gtk = Mock()
        self.indicators = Mock()
        self.tray = rpc_tray.Tray(self.preference, self.gtk, self.indicators)

    def test_menu_initial_state_and_no_write_on_refresh(self):
        self.tray.toggle.set_active.assert_called_with(True)
        self.preference.set_enabled.assert_not_called()
        self.tray.indicator.set_status.assert_called_once_with(
            self.indicators.IndicatorStatus.ACTIVE,
        )

    def test_toggle_saves_and_updates_icon(self):
        self.preference.enabled.return_value = False
        self.tray.toggle.get_active.return_value = False
        self.tray.toggled(self.tray.toggle)
        self.preference.set_enabled.assert_called_once_with(False)
        self.tray.toggle.set_active.assert_called_with(False)
        self.tray.indicator.set_icon_full.assert_called_with(
            "network-offline", "dwl Discord RPC: deaktiviert",
        )

    def test_failed_save_restores_actual_state(self):
        self.preference.set_enabled.side_effect = PermissionError("read-only")
        self.tray.toggle.get_active.return_value = False
        self.tray.toggled(self.tray.toggle)
        self.gtk.MessageDialog.return_value.run.assert_called_once()
        self.tray.toggle.set_active.assert_called_with(True)


if __name__ == "__main__":
    unittest.main()
