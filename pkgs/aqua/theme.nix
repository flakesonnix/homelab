{ pkgs }:
let
  inherit (pkgs) lib;
  buttons = {
    close = {
      color = "#ff5f57";
      glyph = ''<path d="m5.5 5.5 5 5m0-5-5 5"/>'';
    };
    iconify = {
      color = "#febc2e";
      glyph = ''<path d="M5 8h6"/>'';
    };
    max = {
      color = "#28c840";
      glyph = ''<path d="M5 9V5h4m2 2v4H7"/>'';
    };
    max_toggled = {
      color = "#28c840";
      glyph = ''<path d="M5 7h4V3m2 6H7v4"/>'';
    };
  };
  icons = lib.concatMap (
    name:
    lib.concatMap
      (
        hover:
        map
          (
            active:
            let
              button = buttons.${name};
              filename = "${name}${lib.optionalString hover "_hover"}-${
                if active then "active" else "inactive"
              }.svg";
              svg = pkgs.writeText filename ''
                <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
                  <circle cx="8" cy="8" r="5.75" fill="${
                    if active || hover then button.color else "#606168"
                  }" stroke="#000000" stroke-opacity="0.14" stroke-width="0.5"/>
                  ${lib.optionalString hover ''<g fill="none" stroke="#25272c" stroke-width="1.1" stroke-linecap="round">${button.glyph}</g>''}
                </svg>
              '';
            in
            {
              inherit filename svg;
            }
          )
          [
            true
            false
          ]
      )
      [
        true
        false
      ]
  ) (lib.attrNames buttons);
in
pkgs.runCommand "aqua-window-theme" { } ''
  mkdir -p "$out/share/themes/Aqua/labwc"
  ln -s ${./themerc} "$out/share/themes/Aqua/labwc/themerc"
  ${lib.concatMapStringsSep "\n" (
    icon: ''ln -s ${icon.svg} "$out/share/themes/Aqua/labwc/${icon.filename}"''
  ) icons}
''
