"""Exercise the installed SNI icon and its real D-Bus menu on a private bus/Xvfb."""
import os
from pathlib import Path
import subprocess
import sys
import time

from gi.repository import Gio, GLib

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
watcher_interface = "org.kde.StatusNotifierWatcher"
item_interface = "org.kde.StatusNotifierItem"
menu_interface = "com.canonical.dbusmenu"
context = GLib.MainContext.default()
registered = []
marker = Path(os.environ["XDG_CONFIG_HOME"]) / "dwl-scroll/discord-rpc-disabled"
log = Path(os.environ["HOME"]) / "tray.log"
process = None

watcher_xml = '''<node><interface name="org.kde.StatusNotifierWatcher">
  <method name="RegisterStatusNotifierItem"><arg type="s" direction="in"/></method>
  <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
  <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
  <property name="ProtocolVersion" type="i" access="read"/>
  <signal name="StatusNotifierItemRegistered"><arg type="s"/></signal>
</interface></node>'''


def register(connection, sender, path, interface, method, parameters, invocation):
    service = parameters.unpack()[0]
    registered.append((sender, service) if service.startswith("/") else (service, "/StatusNotifierItem"))
    invocation.return_value(None)


def get_property(connection, sender, path, interface, name):
    return {
        "IsStatusNotifierHostRegistered": GLib.Variant("b", True),
        "RegisteredStatusNotifierItems": GLib.Variant("as", []),
        "ProtocolVersion": GLib.Variant("i", 0),
    }[name]


node = Gio.DBusNodeInfo.new_for_xml(watcher_xml)
bus.register_object("/StatusNotifierWatcher", node.interfaces[0], register, get_property, None)
result = bus.call_sync(
    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
    GLib.Variant("(su)", (watcher_interface, 0)), None, Gio.DBusCallFlags.NONE, 2000, None,
)
assert result.unpack() == (1,)


def until(check):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        while context.pending():
            context.iteration(False)
        assert process.poll() is None, log.read_text()
        try:
            result = check()
            if result:
                return result
        except (GLib.Error, AssertionError):
            pass
        time.sleep(0.02)
    raise AssertionError("tray condition timed out: " + log.read_text())


def call(path, interface, method, parameters):
    return bus.call_sync(
        registered[-1][0], path, interface, method, parameters, None,
        Gio.DBusCallFlags.NONE, 2000, None,
    ).unpack()


def item_property(name):
    return call(
        registered[-1][1], "org.freedesktop.DBus.Properties", "Get",
        GLib.Variant("(ss)", (item_interface, name)),
    )[0]


def toggle_item():
    layout = call(
        item_property("Menu"), menu_interface, "GetLayout", GLib.Variant("(iias)", (0, -1, [])),
    )[1]

    def find(node):
        if isinstance(node, GLib.Variant):
            node = node.unpack()
        ident, properties, children = node
        if properties.get("label") == "dwl Discord RPC aktiv":
            return ident, properties
        for child in children:
            result = find(child)
            if result:
                return result

    return find(layout)


def expect_enabled(enabled):
    ident, properties = toggle_item()
    assert properties["toggle-state"] == int(enabled)
    assert item_property("Status") == "Active", "disabled control must remain visible"
    assert item_property("IconName") == ("network-transmit-receive" if enabled else "network-offline")
    return ident


def click(ident):
    call(
        item_property("Menu"), menu_interface, "Event",
        GLib.Variant("(isvu)", (ident, "clicked", GLib.Variant("i", 0), 0)),
    )


with log.open("w") as output:
    try:
        process = subprocess.Popen([sys.argv[1]], stdout=output, stderr=output)
        until(lambda: registered)
        ident = until(lambda: expect_enabled(True))
        click(ident)
        until(lambda: marker.exists())
        until(lambda: expect_enabled(False))
        process.terminate()
        process.wait(timeout=5)
        registered.clear()
        process = subprocess.Popen([sys.argv[1]], stdout=output, stderr=output)
        until(lambda: registered)
        ident = until(lambda: expect_enabled(False))
        click(ident)
        until(lambda: not marker.exists())
        until(lambda: expect_enabled(True))
        print("PASS: real SNI registration, menu toggles, visible disabled icon, saved preference after restart")
    finally:
        if process is not None:
            process.terminate()
            process.wait(timeout=5)
