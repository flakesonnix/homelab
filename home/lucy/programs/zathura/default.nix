{
  config,
  lib,
  pkgs,
  wrappers,
  ...
}:
let
  colors = config.lib.stylix.colors.withHashtag;
  zathuraWrapped =
    (wrappers.wrapperModules.zathura.apply {
      inherit pkgs;
      settings = {
        default-zoom = "fit-width";
        adjust-open = "best-fit";
        font = "Iosevka 12";
        recolor = false;
        scroll-page-aware = true;
        selection-clipboard = "clipboard";
        window-title-basename = true;
        synctex = true;
        page-padding = 12;
        scroll-wrap = true;
        advance-presentation-wrap = true;
        zoom-center = true;
        highlight-color = "${colors.base0D}66";
        highlight-active-color = "${colors.base0A}66";
        search-hilight-color = "${colors.base0A}66";
        search-hilight-active-color = "${colors.base0D}66";
        link-color = "${colors.base0C}";
        link-active-color = "${colors.base0B}";
        form-field-background = "${colors.base01}";
        form-field-border-color = "${colors.base02}";
        statusbar-fg = "${colors.base05}";
        statusbar-bg = "${colors.base00}";
        inputbar-fg = "${colors.base05}";
        inputbar-bg = "${colors.base01}";
        notification-fg = "${colors.base05}";
        notification-bg = "${colors.base00}";
        notification-error-fg = "${colors.base08}";
        notification-error-bg = "${colors.base00}";
        index-fg = "${colors.base05}";
        index-bg = "${colors.base00}";
        index-active-fg = "${colors.base00}";
        index-active-bg = "${colors.base0D}";
        completion-fg = "${colors.base05}";
        completion-bg = "${colors.base01}";
        completion-highlight-fg = "${colors.base00}";
        completion-highlight-bg = "${colors.base0D}";
      };
      mappings = {
        D = "toggle_page_mode";
        i = "recolor";
        r = "reload";
      };
    }).wrapper;
in
{
  config = lib.mkIf config.programs.zathura.enable {
    # HM installs cfg.package when enabled; route the wrapper through it so
    # the bare pkgs.zathura does not also land in the profile.
    programs.zathura.package = zathuraWrapped;
  };
}
