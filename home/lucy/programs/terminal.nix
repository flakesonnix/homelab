{
  lib,
  osConfig,
  ...
}:
let
  terminal = lib.getExe osConfig.lucy.dwlScroll.terminalPackage;
in
{
  home.sessionVariables.TERMINAL = lib.mkForce terminal;

  xdg.terminal-exec = {
    enable = true;
    # Installed system-wide alongside st, not in the imperative home profile.
    package = null;
    settings.default = [ "st.desktop" ];
  };

  dconf.settings."org/gnome/desktop/default-applications/terminal" = {
    exec = terminal;
    exec-arg = "-e";
  };
}
