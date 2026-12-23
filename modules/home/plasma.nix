{
  lib,
  pkgs,
  wrappers,
  osConfig,
  toggles,
  stylixColors,
  frameworkLib,
  ...
}@args:
let
  # Declared by modules/nixos/plasma.nix. The profile is host-driven so the
  # same configuration stays valid on hosts without Plasma.
  mac =
    osConfig.lucy.plasma.macos or {
      enable = false;
      theme = "dark";
      accent = "#0a84ff";
    };

  # homeEnv data functions (schema in modules/nixos/home-env.nix), each
  # receiving exactly the args this module received from homeEnv. Missing
  # keys in a subfile's result default to empty (see merge helpers below).
  look = import ./plasma/look.nix args;
  kwin = import ./plasma/kwin.nix args;
  panels = import ./plasma/panels.nix args;
  apps = import ./plasma/apps.nix args;
  data = [
    look
    kwin
    panels
    apps
  ];

  mergeList = key: lib.concatMap (d: d.${key} or [ ]) data;
  mergeAttrs = key: lib.foldl' (acc: d: acc // (d.${key} or { })) { } data;

  # INI-aware file merge: kdeglobals/kwinrc/kcminputrc/kglobalshortcutsrc are
  # emitted as per-module fragments by look/kwin/apps. Union sections/keys
  # (last wins, first-appearance order); if the last entry is a key-superset
  # of all previous ones (apps' full kdeglobals/kglobalshortcutsrc), keep it
  # verbatim instead.
  parseIni =
    text:
    let
      lines = builtins.filter (l: l != "") (lib.splitString "\n" text);
      step =
        acc: line:
        if lib.hasPrefix "[" line then
          acc // { section = lib.removeSuffix "]" (lib.removePrefix "[" line); }
        else
          acc
          // {
            entries = acc.entries ++ [
              {
                inherit (acc) section;
                key = lib.head (lib.splitString "=" line);
                inherit line;
              }
            ];
          };
    in
    (lib.foldl' step {
      section = "";
      entries = [ ];
    } lines).entries;

  iniKeys = text: map (e: "${e.section}\x00${e.key}") (parseIni text);

  mergeIniTexts =
    texts:
    let
      entries = lib.concatMap parseIni texts;
      sections = lib.unique (map (e: e.section) entries);
      renderSection =
        section:
        let
          secEntries = lib.filter (e: e.section == section) entries;
          keys = lib.unique (map (e: e.key) secEntries);
          lineFor = key: lib.last (map (e: e.line) (lib.filter (e: e.key == key) secEntries));
          body = lib.concatStringsSep "\n" (map lineFor keys);
        in
        "[${section}]\n" + body;
    in
    lib.concatStringsSep "\n\n" (map renderSection sections) + "\n";

  mergeEntryList =
    entries:
    if entries == [ ] then
      { }
    else if lib.length entries == 1 then
      lib.head entries
    else if lib.all (e: e ? text) entries then
      let
        texts = map (e: e.text) entries;
        lastKeys = iniKeys (lib.last texts);
        allKeys = lib.unique (lib.concatMap iniKeys texts);
      in
      if lib.all (k: builtins.elem k lastKeys) allKeys then
        lib.last entries
      else
        {
          text = mergeIniTexts texts;
        }
    else
      lib.last entries;

  mergedFiles =
    let
      paths = lib.unique (lib.concatMap (d: lib.attrNames (d.files or { })) data);
      perPath =
        path:
        mergeEntryList (
          lib.concatMap (d: lib.optional (lib.hasAttr path (d.files or { })) d.files.${path}) data
        );
    in
    lib.genAttrs paths perPath;
in
lib.optionalAttrs (mac.enable or false) {
  packages = mergeList "packages";
  files = mergedFiles;
  sessionVariables = mergeAttrs "sessionVariables";
  systemdUserServices = mergeAttrs "systemdUserServices";
  dconf = mergeAttrs "dconf";
}
