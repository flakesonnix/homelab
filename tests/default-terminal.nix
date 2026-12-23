{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  home = cfg.homeEnv.lucy;
  # Normalized homeEnv file entry -> its text (inline text or store source).
  entryText = e: e.text or (builtins.readFile e.source);
  terminalList = home.files.".config/xdg-terminals.list";
  terminal = cfg.lucy.dwlScroll.terminalPackage;
  command = lib.getExe terminal;
  gnome = home.dconfSettings."org/gnome/desktop/default-applications/terminal";
in
assert home.sessionVariables.TERMINAL == command;
assert lib.elem terminal cfg.environment.systemPackages;
assert lib.elem pkgs.xdg-terminal-exec cfg.environment.systemPackages;
assert lib.hasInfix "st.desktop" (entryText terminalList);
assert gnome.exec == command && gnome.exec-arg == "-e";
pkgs.runCommand "default-terminal"
  {
    nativeBuildInputs = [
      pkgs.xdg-terminal-exec
      pkgs.desktop-file-utils
    ];
  }
  ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_CACHE_HOME="$HOME/.cache"
    export XDG_CONFIG_DIRS="$TMPDIR/empty-config"
    export XDG_DATA_DIRS="${terminal}/share"
    mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CONFIG_DIRS"
    cp ${terminalList.source} "$XDG_CONFIG_HOME/xdg-terminals.list"
    desktop-file-validate ${terminal}/share/applications/st.desktop
    for desktop in GNOME sway niri dwl-scroll ewm; do
      export XDG_CURRENT_DESKTOP="$desktop"
      test "$(xdg-terminal-exec --print-id)" = st.desktop
      xdg-terminal-exec --print-cmd printf '%s\n' 'argument with spaces' > command
      diff -u ${pkgs.writeText "expected-terminal-command" ''
        ${command}
        -e
        printf
        %s\n
        argument with spaces
      ''} command
    done
    touch "$out"
  ''
