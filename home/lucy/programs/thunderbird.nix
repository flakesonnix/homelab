{
  lib,
  pkgs,
  wrappers,
  toggles,
  stylixColors,
  frameworkLib,
  ...
}:
let
  # homeEnv stylixColors carries the same "#rrggbb" values HM exposed as
  # config.lib.stylix.colors.withHashtag; adapt through the same helper
  # the pre-conversion file used (cf. modules/home/waybar.nix).
  theme = frameworkLib.theme.fromStylix { lib.stylix.colors.withHashtag = stylixColors; };
  inherit (theme) colors gradient;
in
lib.optionalAttrs (toggles.thunderbird.enable or false) {
  # No flags/env to preserve (none existed); wrapPackage is a no-op
  # seam, kept identical to the pre-conversion expression.
  packages = [
    (wrappers.lib.wrapPackage {
      inherit pkgs;
      package = pkgs.thunderbird;
    })
  ];

  # Pre-conversion this was xdg.configFile."thunderbird/userChrome.css"
  # (not a profile userChrome: profiles were empty, so HM installed no
  # profile dir/profiles.ini; live path ~/.config/thunderbird/userChrome.css).
  # Content verbatim.
  files = {
    ".config/thunderbird/userChrome.css".text = ''
      /* Thunderbird userChrome.css */
      @namespace url("http://www.mozilla.org/keymaster/gatekeeper/there.is.only.xul");

      /* Hide unnecessary elements */
      #button-appmenu,
      #button-chat,
      #button-address,
      #button-calendar,
      #button-tasks {
        display: none !important;
      }

      /* Compact view */
      treechildren::-moz-tree-row {
        height: 24px !important;
      }

      :root {
        --bg-color: ${colors.base00};
        --fg-color: ${colors.base05};
        --accent-color: ${colors.base0E};
      }

      #navigation-toolbox,
      #toolbar-menubar {
        background: ${
          gradient "90deg" [
            colors.base00
            colors.base01
            colors.base02
          ]
        } !important;
        color: ${colors.base05} !important;
      }

      #folderTree treechildren::-moz-tree-row(selected),
      #threadTree treechildren::-moz-tree-row(selected) {
        background: ${colors.base0E} !important;
      }
    '';
  };

  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };
}
