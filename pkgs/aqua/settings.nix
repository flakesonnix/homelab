{ lib }:
{
  options = {
    workspaces = lib.mkOption {
      type = lib.types.addCheck (lib.types.listOf lib.types.str) (
        xs: xs != [ ] && builtins.length xs <= 9 && lib.unique xs == xs && lib.all (x: x != "") xs
      );
      default = [
        "1"
        "2"
        "3"
        "4"
        "5"
        "6"
        "7"
        "8"
        "9"
      ];
      description = "Workspace names, in keyboard shortcut order (one to nine unique names).";
    };
    font = lib.mkOption {
      type = lib.types.str;
      default = "Inter";
      description = "Aqua UI font; does not change other desktops' font settings.";
    };
    keybindings = lib.mkOption {
      type = lib.types.attrsOf lib.types.lines;
      default = { };
      example."W-e" = ''<action name="Execute" command="thunar" />'';
      description = "labwc key names mapped to XML actions; overrides Aqua defaults. Empty actions unbind a key.";
    };
    windowRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Additional labwc windowRule XML elements, appended after Aqua's dialog rules.";
    };
    dock = {
      hideDelay = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 700;
        description = "Milliseconds before hiding the dock; zero keeps it visible.";
      };
      iconSize = lib.mkOption {
        type = lib.types.ints.between 24 64;
        default = 40;
        description = "Dock icon size in logical pixels.";
      };
      extraPins = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              icon = lib.mkOption { type = lib.types.str; };
              command = lib.mkOption { type = lib.types.nonEmptyListOf lib.types.str; };
            };
          }
        );
        default = [ ];
        description = "Extra pinned launchers, with an icon name and an executable/argument list.";
      };
    };
    idle = {
      lockAfter = lib.mkOption {
        type = lib.types.ints.positive;
        default = 300;
        description = "Idle seconds before locking; suspend always locks independently of this timeout.";
      };
      powerOffAfter = lib.mkOption {
        type = lib.types.ints.positive;
        default = 600;
        description = "Idle seconds before powering displays off; the renderer rejects values at or below lockAfter.";
      };
    };
  };
}
