"""Keep Aqua's supported shortcuts aligned with the effective p53 dwl keymap."""

import json
import sys
import xml.etree.ElementTree as ET


def key(modifiers, symbol):
    return frozenset(modifiers), symbol


bindings = {}
for binding in ET.parse(sys.argv[1]).findall("./keyboard/keybind"):
    *modifiers, symbol = binding.attrib["key"].split("-")
    bindings[key(modifiers, symbol)] = binding.find("action")

modifiers = {"logo": "W", "ctrl": "C", "shift": "S", "alt": "A"}
actions = {
    "showlauncher": "Execute",
    "spawn": "Execute",
    "killclient": "Close",
    "quit": "Exit",
    "scrollmaximize": "ToggleMaximize",
    "togglefullscreen": "ToggleFullscreen",
    "togglefloating": "UnSnap",  # Restore a snapped/maximized floating window.
    "scrollwidth": "ResizeRelative",  # Pixels, not dwl column percentages.
    "focusmon": "FocusOutput",
    "tagmon": "MoveToOutput",
    "view": "GoToDesktop",
    "tag": "SendToDesktop",
}
checked = 0
with open(sys.argv[2]) as reference:
    for row in json.load(reference):
        action = row["action"]
        argument = row.get("arg") or {}
        if action.startswith("scrollfocus"):
            expected = "PreviousWindowImmediate" if argument["i"] < 0 else "NextWindowImmediate"
        elif action.startswith("scrollmove"):
            expected = "MoveRelative"
        elif action in actions:
            if action == "view" and argument.get("all"):
                continue  # labwc cannot show all workspaces at once.
            expected = actions[action]
        else:
            continue  # dwl-only layouts/columns and compositor-handled VT switching.
        combination = key([modifiers[m] for m in row["mods"]], row["key"])
        assert combination in bindings, f"Missing dwl shortcut: {row}"
        actual = bindings[combination]
        assert actual.attrib["name"] == expected, (row, actual.attrib)
        if action in ("view", "tag"):
            destination = str(argument["tag"] + 1) if "tag" in argument else "last"
            assert actual.attrib["to"] == destination
        if action in ("focusmon", "tagmon"):
            assert actual.attrib["direction"] == argument["direction"]
        checked += 1

for combination, command in (
    (key(["W"], "d"), "launcher"),
    (key(["W"], "Return"), "terminal"),
    (key(["W", "C"], "Escape"), "lock"),
    (key(["W", "S"], "a"), "audio"),
    (key(["W", "S"], "p"), "display-power"),
    (key(["W", "S"], "s"), "screenshot area"),
    (key(["W", "C", "S"], "s"), "screenshot all"),
):
    assert bindings[combination].attrib["command"].endswith(" " + command)

assert key(["W"], "q") not in bindings
assert key(["W"], "space") not in bindings
assert key([], "Super_L") not in bindings
assert bindings[key(["W"], "l")].attrib["name"] == "NextWindowImmediate"
assert bindings[key(["W", "S"], "v")].attrib["command"].endswith(" clipboard")
assert checked > 80, f"Only checked {checked} shortcuts"
print(f"Aqua: {checked} supported dwl shortcuts matched")
