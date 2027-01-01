# homeEnv: replaces the Home Manager deployment for lucy.
#
# Subsystem files (home/lucy/**, modules/home/**) are plain data functions:
#   { lib, pkgs, wrappers, osConfig, toggles, stylixColors, frameworkLib, ... }:
#   {
#     packages = [ ];                                   # profile packages
#     files = { ".config/x".text = ...; ".config/y".source = ./.; ".ssh/config" = { source = ...; mode = "copy"; permissions = "0600"; }; };
#     sessionVariables = { FOO = "bar"; };
#     bashrcExtra = ""; profileExtra = "";               # appended to generated shell files
#     systemdUserServices = { "x.service" = { text = "..."; wantedBy = [ "default.target" ]; }; };
#     dconf = { "org/gnome/desktop/interface" = { font-name = "Iosevka 11"; }; };
#     # optional extras pulled by name:
#     alacrittySettings = { }; stylixNixos = { };
#   }
# This module aggregates them, assigns users.users.lucy.packages, and installs
# files/units/session-vars at login via the home-env user service (with the
# same timestamped-backup clobber semantics HM had on p53).
{
  config,
  lib,
  pkgs,
  wrappers,
  frameworkLib,
  ...
}:
let
  homeData = frameworkLib.framework.home.loadHomeDirectory {
    inherit lib;
    root = ../../data/home/lucy;
    args = {
      osConfig = config;
      inherit pkgs;
    };
  };
  merged = frameworkLib.framework.home.applyHome {
    inherit lib;
    home = homeData;
    roleRoot = ../../data/roles;
    bundleRoot = ../../data/bundles;
    packageRegistry = frameworkLib.packageRegistry {
      inherit pkgs;
      root = ../../data/packages;
    } "home";
    packagePath = [
      "lucy"
      "programs"
    ];
  };
  toggles = merged.programs or { };
  settings = merged.settings or { };

  # Stylix palette with "#rrggbb" strings (mirrors HM's
  # config.lib.stylix.colors.withHashtag; NixOS stylix exposes the same
  # scheme attrs under config.lib.stylix.colors).
  stylixColors =
    let
      cs = config.lib.stylix.colors or { };
    in
    lib.mapAttrs (n: _: "#${cs."${n}-hex"}") (
      lib.filterAttrs (n: _: builtins.match "base[0-9A-F][0-9A-F]" n != null) cs
    );

  subArgs = {
    inherit
      lib
      pkgs
      wrappers
      frameworkLib
      toggles
      stylixColors
      ;
    osConfig = config;
    colors = stylixColors;
    # From merged data, NOT config.stylix.enable: reading the NixOS stylix
    # config while computing it (via the stylix subsystem) recurses.
    stylixEnabled = (merged.stylix or { }).enable or false;
  };

  # Imported separately (in addition to subsystemFiles) so that assigning
  # config.stylix below never forces all subsystem imports: only this file
  # contributes stylixNixos, and forcing it cannot blackhole other files.
  stylixData = import ../../modules/home/stylix.nix subArgs;

  alacrittyData = import ../../home/lucy/programs/alacritty/default.nix subArgs;
  shellData = import ../../home/lucy/shell.nix subArgs;
  subsystemFiles = [
    ../../home/lucy/editor.nix
    ../../home/lucy/git.nix
    ../../home/lucy/programs/terminal.nix
    ../../home/lucy/programs/fuzzel.nix
    ../../home/lucy/programs/htop.nix
    ../../home/lucy/programs/btop.nix
    ../../home/lucy/programs/bat/default.nix
    ../../home/lucy/programs/fzf/default.nix
    ../../home/lucy/programs/firefox.nix
    ../../home/lucy/programs/gnome-theme.nix
    ../../home/lucy/programs/gnome-shell.nix
    ../../home/lucy/programs/thunderbird.nix
    ../../home/lucy/programs/vesktop.nix
    ../../home/lucy/programs/clementine.nix
    ../../home/lucy/programs/halloy.nix
    ../../home/lucy/programs/virt-manager.nix
    ../../home/lucy/programs/zathura/default.nix
    ../../home/lucy/programs/eww.nix
    ../../home/lucy/programs/rofi.nix
    ../../home/lucy/programs/easyeffects.nix
    ../../modules/home/opencode.nix
    ../../modules/home/plasma.nix
    ../../modules/home/ssh.nix
    ../../modules/home/stylix.nix
    ../../modules/home/waybar.nix
    ../../modules/home/dunst.nix
  ];
  subsystemData = [
    alacrittyData
    shellData
  ]
  ++ map (f: import f subArgs) subsystemFiles;

  mergeList = key: lib.concatMap (d: d.${key} or [ ]) subsystemData;
  mergeAttrs = key: lib.foldl' (acc: d: acc // (d.${key} or { })) { } subsystemData;

  allPackages = mergeList "packages";
  allFiles = mergeAttrs "files";
  allSessionVariables = mergeAttrs "sessionVariables";
  allServices = mergeAttrs "systemdUserServices";
  allDconf = mergeAttrs "dconf";

  duplicateFiles =
    let
      paths =
        lib.concatMap (d: lib.attrNames (d.files or { })) subsystemData ++ lib.attrNames generatedFiles;
    in
    lib.unique (lib.filter (p: lib.count (x: x == p) paths > 1) paths);

  # applyHome renders selected registry names into merged.lucy.programs
  # ({name = true}); collect from there (same as the old HM packages.nix).
  registryPackages =
    let
      packageFramework = frameworkLib.framework.package;
      registry = frameworkLib.packageRegistry {
        inherit pkgs;
        root = ../../data/packages;
      } "home";
    in
    packageFramework.collectTargetPackages {
      enabledAttrs = merged.lucy.programs or { };
      inherit registry;
      target = "home";
    };

  # applyHome's result is config-shaped: data settings lands under
  # merged.home.* (there is no merged.settings key).
  settingsPackages = (merged.home or { }).packages or [ ];
  settingsSessionVariables = (merged.home or { }).sessionVariables or { };
  nhPackage = lib.optional (toggles.nh.enable or false) pkgs.nh;
  nhSessionVariables = lib.optionalAttrs (toggles.nh ? osFlake) {
    NH_FLAKE = toggles.nh.osFlake;
  };

  finalPackages = allPackages ++ registryPackages ++ settingsPackages ++ nhPackage;
  finalSessionVariables = settingsSessionVariables // allSessionVariables // nhSessionVariables;

  stylixFromSettings = lib.filterAttrs (
    n: _:
    builtins.elem n [
      "enable"
      "polarity"
      "base16Scheme"
      "image"
      "fonts"
      "cursor"
      "opacity"
    ]
  ) (merged.stylix or { });
  stylixFromSubsystem = stylixData.stylixNixos or { };

  # GVariant rendering for dconf keyfiles (strings/bools/ints/floats/lists).
  gvEscape = s: lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] s;
  gv =
    v:
    if lib.isBool v then
      lib.boolToString v
    else if lib.isInt v || lib.isFloat v then
      toString v
    else if builtins.isString v then
      "'${gvEscape v}'"
    else if builtins.isList v then
      "[${lib.concatMapStringsSep ", " gv v}]"
    else
      throw "homeEnv: unsupported dconf value type for ${builtins.toJSON v}";
  dconfKeyfile = pkgs.writeText "home-env-dconf-keyfile" (
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        section: entries:
        "[${section}]\n" + lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}=${gv v}") entries)
      ) allDconf
    )
    + "\n"
  );

  sessionVarsText = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (k: v: "export ${k}=${lib.escapeShellArg (toString v)}") finalSessionVariables
  );
  environmentConfText = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (k: v: "${k}=${toString v}") finalSessionVariables
  );

  normalizeFile =
    _path: entry:
    {
      mode = entry.mode or "link";
      permissions = entry.permissions or null;
      dirPermissions = entry.dirPermissions or null;
      source = if entry ? text then pkgs.writeText "home-env-file" entry.text else entry.source;
    }
    // lib.optionalAttrs (entry ? text) { inherit (entry) text; };
  bashrcFragments = lib.concatStringsSep "\n" (map (d: d.bashrcExtra or "") subsystemData);
  profileFragments = lib.concatStringsSep "\n" (map (d: d.profileExtra or "") subsystemData);

  # The shell subsystem owns the base .bashrc/.profile texts; other
  # subsystems contribute bashrcExtra/profileExtra fragments appended here.
  generatedFiles =
    lib.optionalAttrs (shellData ? bashrcBase) {
      ".bashrc".text = shellData.bashrcBase + "\n" + bashrcFragments;
    }
    // lib.optionalAttrs (shellData ? profileBase) {
      ".profile".text = shellData.profileBase + "\n" + profileFragments;
    };
  allFilesFinal = allFiles // generatedFiles;
  normalizedFiles = lib.mapAttrs normalizeFile allFilesFinal;

  installLine =
    relPath: file:
    let
      target = ''"$HOME/${relPath}"'';
      managed = ''grep -qxF '${relPath}' "$STATE_DIR/manifest" 2>/dev/null'';
      backup = ''mv ${target} "${target}.hm-backup-$(date +%Y%m%d%H%M%S)"'';
      mkdir =
        ''mkdir -p "$(dirname ${target})"''
        + lib.optionalString (
          file.dirPermissions != null
        ) ''&& chmod ${file.dirPermissions} "$(dirname ${target})"'';
      chmodTmp = lib.optionalString (
        file.permissions != null
      ) "chmod ${file.permissions} \"${target}.home-env-tmp\" && ";
    in
    if file.mode == "copy" then
      lib.concatStringsSep "\n" [
        mkdir
        ''if [ ! -e ${target} ] || [ -L ${target} ] || ${managed}; then cp "${file.source}" "${target}.home-env-tmp" && ${chmodTmp}mv "${target}.home-env-tmp" ${target}; else ${backup}; cp "${file.source}" "${target}.home-env-tmp" && ${chmodTmp}mv "${target}.home-env-tmp" ${target}; fi''
      ]
    else
      lib.concatStringsSep "\n" [
        mkdir
        ''if [ -L ${target} ] || [ ! -e ${target} ] || ${managed}; then ln -sfn "${file.source}" ${target}; else ${backup}; ln -sfn "${file.source}" ${target}; fi''
      ];
  installLines = lib.mapAttrsToList installLine normalizedFiles;

  unitLines = lib.mapAttrsToList (
    name: unit:
    let
      inherit (unit) text;
      src = pkgs.writeText "home-env-unit-agnostic" text;
    in
    ''
      mkdir -p "$HOME/.config/systemd/user"
      cat "${src}" > "$HOME/.config/systemd/user/${name}.tmp" && mv "$HOME/.config/systemd/user/${name}.tmp" "$HOME/.config/systemd/user/${name}"
    ''
    + lib.concatStringsSep "\n" (
      map (target: ''
        mkdir -p "$HOME/.config/systemd/user/${target}.wants"
        ln -sfn "../${name}" "$HOME/.config/systemd/user/${target}.wants/${name}"
      '') (unit.wantedBy or [ ])
    )
  ) allServices;

  activationScript = pkgs.writeShellScript "home-env-activate" (
    lib.concatStringsSep "\n" (
      [
        "set -eu"
        ''STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/home-env"''
        ''mkdir -p "$STATE_DIR"''
        # Legacy cleanup (was home.activation in modules/home/stylix.nix).
        ''kvantum_dir="$HOME/.config/Kvantum/Base16Kvantum"; [ -L "$kvantum_dir" ] && rm -f "$kvantum_dir" || true''
      ]
      ++ installLines
      ++ [
        # Session variables for login/interactive shells sourcing this file.
        ''mkdir -p "$HOME/.local/state/home-env"''
        ''
          cat > "$HOME/.local/state/home-env/session-vars.sh.tmp" <<'EOFSESSIONVARS'
          ${sessionVarsText}
          EOFSESSIONVARS''
        ''mv "$HOME/.local/state/home-env/session-vars.sh.tmp" "$HOME/.local/state/home-env/session-vars.sh"''
      ]
      ++ lib.optional (finalSessionVariables != { }) ''
                mkdir -p "$HOME/.config/environment.d"
                cat > "$HOME/.config/environment.d/10-home-env.conf.tmp" <<'EOFENVCONF'
        ${environmentConfText}
        EOFENVCONF
                mv "$HOME/.config/environment.d/10-home-env.conf.tmp" "$HOME/.config/environment.d/10-home-env.conf"
      ''
      ++ unitLines
      ++ lib.optional (allDconf != { }) ''
        if command -v dconf >/dev/null 2>&1; then dconf load / < "${dconfKeyfile}" || true; fi
      ''
      ++ [
        # Fontconfig per-directory cache does not reliably invalidate across
        # profile generations (was home.activation in stylix.nix).
        ''rm -rf "$HOME/.cache/fontconfig" 2>/dev/null || true''
        ''printf '%s\n' ${lib.escapeShellArg (lib.concatStringsSep "\n" (lib.attrNames normalizedFiles))} > "$STATE_DIR/manifest.tmp" && mv "$STATE_DIR/manifest.tmp" "$STATE_DIR/manifest"''
        "systemctl --user daemon-reload 2>/dev/null || true"
      ]
    )
  );
in
{
  options.homeEnv.lucy = {
    enable = lib.mkEnableOption "homeEnv user environment for lucy" // {
      default = true;
    };
    packages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      readOnly = true;
      description = "Aggregated profile packages (subsystems + registry + settings).";
    };
    files = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      readOnly = true;
      description = "Normalized home files: path -> { source, mode, permissions?, text? }.";
    };
    sessionVariables = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
    };
    dconfSettings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      readOnly = true;
    };
    systemdUserServices = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
    };
    alacrittySettings = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
    };
  };

  config = lib.mkIf config.homeEnv.lucy.enable {
    assertions = [
      {
        assertion = duplicateFiles == [ ];
        message = "homeEnv: duplicate file targets across subsystems: ${lib.concatStringsSep ", " duplicateFiles}";
      }
      {
        assertion = !(merged ? wayland);
        message = "homeEnv: merged data contains wayland.* (swayfx block) which has no wrappers replacement; port or disable in data/home/lucy/settings.nix";
      }
      {
        assertion = !((merged.services or { }).swayidle.enable or false);
        message = "homeEnv: services.swayidle has no wrappers replacement yet (inside swayfx settings block)";
      }
    ];

    homeEnv.lucy = {
      packages = finalPackages;
      files = normalizedFiles;
      sessionVariables = finalSessionVariables;
      dconfSettings = allDconf;
      systemdUserServices = lib.attrNames allServices;
      alacrittySettings = alacrittyData.alacrittySettings or { };
    };

    users.users.lucy.packages = finalPackages;

    stylix = stylixFromSettings // stylixFromSubsystem;

    # HM stylix gtk flatpakSupport override (no homeEnv services channel).
    services.flatpak =
      let
        flatpak = (merged.services or { }).flatpak or { };
        settings = flatpak.overrides.settings or { };
      in
      flatpak
      // {
        overrides = (flatpak.overrides or { }) // {
          settings = settings // {
            global = (settings.global or { }) // {
              Context.filesystems = [ "~/.themes/adw-gtk3:ro" ];
              Environment.GTK_THEME = "adw-gtk3";
            };
          };
        };
      };

    systemd.user.services.home-env = {
      description = "homeEnv: install lucy home files, units, session vars";
      after = [ "default.target" ];
      wantedBy = [ "default.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe' activationScript "home-env-activate";
        RemainAfterExit = true;
      };
    };

    warnings = [ ];
  };
}
