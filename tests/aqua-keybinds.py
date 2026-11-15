"""Check the macOS-style desktop keys without stealing client editing keys."""

import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
bindings = {binding.attrib["key"]: binding.find("action")
            for binding in root.findall("./keyboard/keybind")}
for combination, command in {
    "W-space": "launcher",
    "W-Tab": "next-app",
    "W-S-Tab": "previous-app",
    "W-q": "close-app",
    "W-w": "close-window",
    "W-h": "hide-app",
    "W-A-h": "hide-others",
    "W-C-q": "lock",
    "W-S-q": "session-menu",
    "W-S-3": "screenshot all",
    "W-S-4": "screenshot area",
    "W-C-S-3": "screenshot all clipboard",
    "W-C-S-4": "screenshot area clipboard",
    "C-Up": "overview",
}.items():
    action = bindings[combination]
    assert action.attrib["name"] == "Execute", combination
    assert action.attrib["command"].endswith(" " + command), combination

assert bindings["W-m"].attrib["name"] == "Iconify"
assert bindings["W-C-f"].attrib["name"] == "ToggleFullscreen"
assert bindings["W-F3"].attrib["name"] == "ToggleShowDesktop"
assert bindings["W-grave"].attrib == {"name": "NextWindow", "identifier": "current", "workspace": "all"}
assert bindings["W-S-grave"].attrib["name"] == "PreviousWindow"
for direction in ("Left", "Right"):
    assert bindings[f"C-{direction}"].attrib["to"] == direction.lower()

# Cmd+comma belongs to app preferences; copy/paste/find/new must reach clients.
for symbol in ("c", "v", "f", "n", "s", "a", "z", "comma"):
    assert f"W-{symbol}" not in bindings, symbol
for old_dwl_key in ("W-d", "W-l", "W-C-Escape", "W-S-e", "W-S-s"):
    assert old_dwl_key not in bindings, old_dwl_key
assert root.findtext("./theme/titlebar/layout") == "close,iconify,max:"
assert root.find("./mouse/context[@name='Maximize']/mousebind[@button='Left']/action").attrib["name"] == "ToggleFullscreen"
assert root.find("./mouse/context[@name='Maximize']/mousebind[@button='A-Left']/action").attrib["name"] == "ToggleMaximize"
print("Aqua: macOS-style keys, app/window distinction and left traffic lights checked")
