{
  config,
  lib,
  pkgs,
  wrappers,
  ...
}:
let
  batWrapped =
    (wrappers.wrapperModules.bat.apply {
      inherit pkgs;
      # base16-stylix theme file is provided by stylix.targets.bat (XDG themes dir).
      "bat-config".content = ''
        --pager='less -FR'
        --style=numbers,changes,header,grid
        --theme=base16-stylix
        --tabs=2
      '';
    }).wrapper;
in
{
  config = lib.mkIf config.programs.bat.enable {
    # HM installs cfg.package and would write its own XDG config; the wrapper
    # (BAT_CONFIG_PATH) is the single config writer. programs.bat.enable stays
    # the toggle because the stylix bat target keys off it for the theme file.
    programs.bat.package = batWrapped;
    xdg.configFile."bat/config".enable = lib.mkForce false;
  };
}
