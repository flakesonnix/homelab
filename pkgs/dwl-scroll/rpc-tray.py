#!/usr/bin/env python3
"""Session-local tray control for dwl's RPC; never touches other RPC clients."""
import os
from pathlib import Path


class Preference:
    def __init__(self):
        config_home = os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config"
        self.marker = Path(config_home) / "dwl-scroll" / "discord-rpc-disabled"

    def enabled(self):
        try:
            self.marker.lstat()
        except FileNotFoundError:
            return True
        except OSError:
            return False
        return False

    def set_enabled(self, enabled):
        if enabled:
            self.marker.unlink(missing_ok=True)
        else:
            self.marker.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            try:
                # Exclusive creation cannot follow an existing symlink.
                fd = os.open(self.marker, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            except FileExistsError:
                return
            os.close(fd)


class Tray:
    def __init__(self, preference, Gtk, AppIndicator3):
        self.preference = preference
        self.Gtk = Gtk
        self.indicator = AppIndicator3.Indicator.new(
            "dwl-scroll-rpc", "network-transmit-receive",
            AppIndicator3.IndicatorCategory.APPLICATION_STATUS,
        )
        self.indicator.set_title("dwl Discord RPC")
        self.indicator.set_status(AppIndicator3.IndicatorStatus.ACTIVE)
        menu = Gtk.Menu()
        title = Gtk.MenuItem(label="dwl Discord RPC")
        title.set_sensitive(False)
        menu.append(title)
        self.toggle = Gtk.CheckMenuItem(label="dwl Discord RPC aktiv")
        self.handler = self.toggle.connect("toggled", self.toggled)
        menu.append(self.toggle)
        note = Gtk.MenuItem(label="Clementine-RPC bleibt unverändert")
        note.set_sensitive(False)
        menu.append(note)
        menu.show_all()
        self.indicator.set_menu(menu)
        self.refresh()

    def refresh(self):
        enabled = self.preference.enabled()
        self.toggle.handler_block(self.handler)
        self.toggle.set_active(enabled)
        self.toggle.handler_unblock(self.handler)
        self.indicator.set_icon_full(
            "network-transmit-receive" if enabled else "network-offline",
            "dwl Discord RPC: " + ("aktiviert" if enabled else "deaktiviert"),
        )
        return True

    def toggled(self, item):
        try:
            self.preference.set_enabled(item.get_active())
        except OSError as error:
            dialog = self.Gtk.MessageDialog(
                message_type=self.Gtk.MessageType.ERROR,
                buttons=self.Gtk.ButtonsType.CLOSE,
                text="dwl-RPC konnte nicht geändert werden",
            )
            dialog.format_secondary_text(str(error))
            dialog.run()
            dialog.destroy()
        self.refresh()


def main():
    import gi

    gi.require_version("Gtk", "3.0")
    gi.require_version("AyatanaAppIndicator3", "0.1")
    from gi.repository import AyatanaAppIndicator3, GLib, Gtk

    tray = Tray(Preference(), Gtk, AyatanaAppIndicator3)
    GLib.timeout_add_seconds(1, tray.refresh)
    Gtk.main()


if __name__ == "__main__":
    main()
