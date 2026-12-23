{
  lib,
  osConfig,
  ...
}:
let
  terminal = lib.getExe osConfig.lucy.dwlScroll.terminalPackage;
in
{
  packages = [ ];

  # Replicates HM xdg.terminal-exec: settings.default = [ "st.desktop" ]
  # generates xdg.configFile."xdg-terminals.list" (= .config/xdg-terminals.list)
  # with text = lib.concatLines [ "st.desktop" ]. Package stays null:
  # st is installed system-wide (NixOS side), not in the home profile.
  files = {
    ".config/xdg-terminals.list".text = lib.concatLines [ "st.desktop" ];
  };

  sessionVariables.TERMINAL = terminal;

  systemdUserServices = { };

  dconf = {
    "org/gnome/desktop/default-applications/terminal" = {
      exec = terminal;
      exec-arg = "-e";
    };
  };
}
