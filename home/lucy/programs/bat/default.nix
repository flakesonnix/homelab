{
  lib,
  pkgs,
  wrappers,
  toggles,
  ...
}:
let
  batWrapped =
    (wrappers.wrapperModules.bat.apply {
      inherit pkgs;
      # base16-stylix theme file is provided by the stylix subsystem as a
      # homeEnv file (XDG themes dir).
      "bat-config".content = ''
        --pager='less -FR'
        --style=numbers,changes,header,grid
        --theme=base16-stylix
        --tabs=2
      '';
    }).wrapper;
in
{
  packages = lib.optional (toggles.bat.enable or false) batWrapped;
}
