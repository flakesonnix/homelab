{
  lib,
  pkgs,
  wrappers,
  toggles,
  ...
}:
lib.optionalAttrs (toggles.git.enable or false) {
  packages = [
    (wrappers.wrapperModules.git.apply {
      inherit pkgs;
      settings = {
        user = {
          name = "Lucy";
          email = "lucy@example.com";
        };
        alias = {
          co = "checkout";
          st = "status";
          ci = "commit";
          br = "branch";
          lg = "log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr)%Creset' --abbrev-commit --date=relative";
        };
        core = {
          editor = "nvim";
          pager = "less -FR";
        };
        init = {
          defaultBranch = "main";
        };
        pull = {
          rebase = true;
        };
        url = {
          "https://github.com/" = {
            insteadOf = "gh:";
          };
        };
      };
    }).wrapper
  ];
  files = { };
  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };
}
