{
  lib,
  pkgs,
  wrappers,
  osConfig,
  stylixColors,
  ...
}:
let
  colors = stylixColors;
  stripHash = lib.removePrefix "#";
  terminal = lib.getExe osConfig.lucy.dwlScroll.terminalPackage;
  fuzzelWrapped = wrappers.wrapperModules.fuzzel.apply {
    inherit pkgs;
    settings = {
      main = {
        terminal = "${terminal} -e";
        layer = "overlay";
        font = "Iosevka:size=13";
        icon-theme = "Papirus-Dark";
        width = 52;
        lines = 9;
        horizontal-pad = 24;
        vertical-pad = 18;
        inner-pad = 16;
        prompt = "cyber >  ";
        dpi-aware = "yes";
        show-actions = "yes";
      };
      border = {
        width = 2;
        radius = 22;
      };
      colors = {
        background = "${stripHash colors.base00}ee";
        text = "${stripHash colors.base05}ff";
        prompt = "${stripHash colors.base0E}ff";
        placeholder = "${stripHash colors.base04}ff";
        input = "${stripHash colors.base07}ff";
        match = "${stripHash colors.base0C}ff";
        selection = "${stripHash colors.base0E}ff";
        selection-text = "${stripHash colors.base00}ff";
        selection-match = "${stripHash colors.base07}ff";
        counter = "${stripHash colors.base0A}ff";
        border = "${stripHash colors.base0E}ff";
      };
    };
  };
in
{
  packages = [
    pkgs.iosevka
    fuzzelWrapped.wrapper
  ];

  # Absolute-path invocations (`lib.getExe pkgs.fuzzel` in niri/settings
  # configs) bypass the wrapper's --config flag; mirror the same generated
  # ini at the default XDG path so both invocation styles see this config.
  files.".config/fuzzel/fuzzel.ini".source = fuzzelWrapped."fuzzel.ini".path;
}
