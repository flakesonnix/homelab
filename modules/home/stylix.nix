{
  lib,
  pkgs,
  stylixColors,
  osConfig,
  stylixEnabled,
  ...
}:
let
  # The previous HM module gated everything on stylix being enabled
  # (`config = lib.mkIf config.stylix.enable { ... }`); preserve that by
  # gating the whole homeEnv return on the NixOS-side stylix enable.
  # Core merges the settings stylix subset (enable/polarity/image/
  # base16Scheme) under `stylixNixos`, so `enable` is not set here.
  enabled = stylixEnabled;

  # Cursor: was `home.pointerCursor.{package,name,size}` from
  # data/bundles/core.nix (home.pointerCursor). The NixOS stylix cursor
  # module only exports XCURSOR_SIZE system-wide; it does not install
  # the cursor package into the user profile, so the package is also
  # listed in `packages` below (HM's pointerCursor put it in the
  # profile for gtk/XCURSOR_THEME lookup).
  cursorPackage = pkgs.callPackage ../../home/lucy/cursors/default.nix { };
  cursorName = "HelloKittyPeachMilkDonut";
  cursorSize = 32;

  # Gtk theme: was set by the HM stylix gtk target
  # (`gtk.theme = { package = pkgs.adw-gtk3; name = "adw-gtk3"; }`).
  # The NixOS stylix gtk target only enables programs.dconf; it writes
  # no gtk.css/theme files, so the HM user outputs are replicated in
  # `files` below. settings.ini/.gtkrc-2.0 are owned by the
  # gnome-theme subsystem and are intentionally not duplicated here.
  gtkThemePackage = pkgs.adw-gtk3;
  gtkThemeName = "adw-gtk3";

  hex = name: lib.removePrefix "#" stylixColors.${name};
  # Mirrors base16.nix: baseXX-dec-{r,g,b} = toString (hex2dec / 256.0).
  decChannel = pair: toString (lib.fromHexString pair / 256.0);
  base01Hex = hex "base01";

  # Verbatim copy of stylix modules/bat/base16-stylix.tmTheme.mustache
  # (stylix store source). The NixOS stylix module has no bat target;
  # render by substituting {{baseXX-hex}} with the stylixColors hex.
  batTemplate = ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <!-- Original template: https://github.com/sharkdp/bat/blob/master/assets/themes/base16.tmTheme -->
    <!-- Copyright (c) 2018-2023 bat-developers (https://github.com/sharkdp/bat). -->
    <plist version="1.0">
        <dict>
            <key>author</key>
            <string>Template: Chris Kempson, Scheme: Mitchell Kember</string>
            <key>name</key>
            <string>Base16 Stylix</string>
            <key>colorSpaceName</key>
            <string>sRGB</string>
            <key>settings</key>
            <array>
                <dict>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base00-hex}}</string>
                        <key>caret</key>
                        <string>#{{base05-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                        <key>invisibles</key>
                        <string>#{{base03-hex}}</string>
                        <key>lineHighlight</key>
                        <string>#{{base03-hex}}</string>
                        <key>selection</key>
                        <string>#{{base02-hex}}</string>
                        <key>gutter</key>
                        <string>#{{base01-hex}}</string>
                        <key>gutterForeground</key>
                        <string>#{{base03-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Text</string>
                    <key>scope</key>
                    <string>variable.parameter.function</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Comments</string>
                    <key>scope</key>
                    <string>comment, punctuation.definition.comment</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base03-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Punctuation</string>
                    <key>scope</key>
                    <string>punctuation.definition.string, punctuation.definition.variable, punctuation.definition.string, punctuation.definition.parameters, punctuation.definition.string, punctuation.definition.array</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Delimiters</string>
                    <key>scope</key>
                    <string>none</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Operators</string>
                    <key>scope</key>
                    <string>keyword.operator</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Keywords</string>
                    <key>scope</key>
                    <string>keyword</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Variables</string>
                    <key>scope</key>
                    <string>variable</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Functions</string>
                    <key>scope</key>
                    <string>entity.name.function, meta.require, support.function.any-method</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0D-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Labels</string>
                    <key>scope</key>
                    <string>entity.name.label</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0F-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Classes</string>
                    <key>scope</key>
                    <string>support.class, entity.name.class, entity.name.type.class, entity.name</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0A-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Classes</string>
                    <key>scope</key>
                    <string>meta.class</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base07-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Methods</string>
                    <key>scope</key>
                    <string>keyword.other.special-method</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0D-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Storage</string>
                    <key>scope</key>
                    <string>storage</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Support</string>
                    <key>scope</key>
                    <string>support.function</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0C-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Strings, Inherited Class</string>
                    <key>scope</key>
                    <string>string, constant.other.symbol, entity.other.inherited-class</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0B-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Integers</string>
                    <key>scope</key>
                    <string>constant.numeric</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Floats</string>
                    <key>scope</key>
                    <string>none</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Boolean</string>
                    <key>scope</key>
                    <string>none</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Constants</string>
                    <key>scope</key>
                    <string>constant</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Tags</string>
                    <key>scope</key>
                    <string>entity.name.tag</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base08-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Attributes</string>
                    <key>scope</key>
                    <string>entity.other.attribute-name</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Attribute IDs</string>
                    <key>scope</key>
                    <string>entity.other.attribute-name.id, punctuation.definition.entity</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0D-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Selector</string>
                    <key>scope</key>
                    <string>meta.selector</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Values</string>
                    <key>scope</key>
                    <string>none</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Headings</string>
                    <key>scope</key>
                    <string>markup.heading, punctuation.definition.heading, entity.name.section</string>
                    <key>settings</key>
                    <dict>
                        <key>fontStyle</key>
                        <string></string>
                        <key>foreground</key>
                        <string>#{{base0D-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Units</string>
                    <key>scope</key>
                    <string>keyword.other.unit</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Bold</string>
                    <key>scope</key>
                    <string>markup.bold, punctuation.definition.bold</string>
                    <key>settings</key>
                    <dict>
                        <key>fontStyle</key>
                        <string>bold</string>
                        <key>foreground</key>
                        <string>#{{base0A-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Italic</string>
                    <key>scope</key>
                    <string>markup.italic, punctuation.definition.italic</string>
                    <key>settings</key>
                    <dict>
                        <key>fontStyle</key>
                        <string>italic</string>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Code</string>
                    <key>scope</key>
                    <string>markup.raw.inline</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0B-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Link Text</string>
                    <key>scope</key>
                    <string>string.other.link, punctuation.definition.string.end.markdown, punctuation.definition.string.begin.markdown</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base08-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Link Url</string>
                    <key>scope</key>
                    <string>meta.link</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Quotes</string>
                    <key>scope</key>
                    <string>markup.quote</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base09-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Separator</string>
                    <key>scope</key>
                    <string>meta.separator</string>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base02-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base05-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Inserted</string>
                    <key>scope</key>
                    <string>markup.inserted</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0B-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Deleted</string>
                    <key>scope</key>
                    <string>markup.deleted</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base08-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Changed</string>
                    <key>scope</key>
                    <string>markup.changed</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Colors</string>
                    <key>scope</key>
                    <string>constant.other.color</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0C-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Regular Expressions</string>
                    <key>scope</key>
                    <string>string.regexp</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0C-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Escape Characters</string>
                    <key>scope</key>
                    <string>constant.character.escape</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0C-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Embedded</string>
                    <key>scope</key>
                    <string>punctuation.section.embedded, variable.interpolation</string>
                    <key>settings</key>
                    <dict>
                        <key>foreground</key>
                        <string>#{{base0E-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Illegal</string>
                    <key>scope</key>
                    <string>invalid.illegal</string>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base08-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base07-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Broken</string>
                    <key>scope</key>
                    <string>invalid.broken</string>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base09-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base00-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Deprecated</string>
                    <key>scope</key>
                    <string>invalid.deprecated</string>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base0F-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base07-hex}}</string>
                    </dict>
                </dict>
                <dict>
                    <key>name</key>
                    <string>Unimplemented</string>
                    <key>scope</key>
                    <string>invalid.unimplemented</string>
                    <key>settings</key>
                    <dict>
                        <key>background</key>
                        <string>#{{base03-hex}}</string>
                        <key>foreground</key>
                        <string>#{{base07-hex}}</string>
                    </dict>
                </dict>
            </array>
            <key>uuid</key>
            <string>uuid</string>
        </dict>
    </plist>
  '';
  batTheme =
    lib.replaceStrings
      [
        "{{base00-hex}}"
        "{{base01-hex}}"
        "{{base02-hex}}"
        "{{base03-hex}}"
        "{{base04-hex}}"
        "{{base05-hex}}"
        "{{base06-hex}}"
        "{{base07-hex}}"
        "{{base08-hex}}"
        "{{base09-hex}}"
        "{{base0A-hex}}"
        "{{base0B-hex}}"
        "{{base0C-hex}}"
        "{{base0D-hex}}"
        "{{base0E-hex}}"
        "{{base0F-hex}}"
      ]
      (map hex [
        "base00"
        "base01"
        "base02"
        "base03"
        "base04"
        "base05"
        "base06"
        "base07"
        "base08"
        "base09"
        "base0A"
        "base0B"
        "base0C"
        "base0D"
        "base0E"
        "base0F"
      ])
      batTemplate;

  # Verbatim copy of stylix modules/gtk/gtk.css.mustache.
  gtkTemplate = ''
    @define-color accent_color #{{base0D-hex}};
    @define-color accent_bg_color #{{base0D-hex}};
    @define-color accent_fg_color #{{base00-hex}};
    @define-color destructive_color #{{base08-hex}};
    @define-color destructive_bg_color #{{base08-hex}};
    @define-color destructive_fg_color #{{base00-hex}};
    @define-color success_color #{{base0B-hex}};
    @define-color success_bg_color #{{base0B-hex}};
    @define-color success_fg_color #{{base00-hex}};
    @define-color warning_color #{{base0E-hex}};
    @define-color warning_bg_color #{{base0E-hex}};
    @define-color warning_fg_color #{{base00-hex}};
    @define-color error_color #{{base08-hex}};
    @define-color error_bg_color #{{base08-hex}};
    @define-color error_fg_color #{{base00-hex}};
    @define-color window_bg_color #{{base00-hex}};
    @define-color window_fg_color #{{base05-hex}};
    @define-color view_bg_color #{{base00-hex}};
    @define-color view_fg_color #{{base05-hex}};
    @define-color headerbar_bg_color #{{base01-hex}};
    @define-color headerbar_fg_color #{{base05-hex}};
    @define-color headerbar_border_color rgba({{base01-dec-r}}, {{base01-dec-g}}, {{base01-dec-b}}, 0.7);
    @define-color headerbar_backdrop_color @window_bg_color;
    @define-color headerbar_shade_color rgba(0, 0, 0, 0.07);
    @define-color headerbar_darker_shade_color rgba(0, 0, 0, 0.07);
    @define-color sidebar_bg_color #{{base01-hex}};
    @define-color sidebar_fg_color #{{base05-hex}};
    @define-color sidebar_backdrop_color @window_bg_color;
    @define-color sidebar_shade_color rgba(0, 0, 0, 0.07);
    @define-color secondary_sidebar_bg_color @sidebar_bg_color;
    @define-color secondary_sidebar_fg_color @sidebar_fg_color;
    @define-color secondary_sidebar_backdrop_color @sidebar_backdrop_color;
    @define-color secondary_sidebar_shade_color @sidebar_shade_color;
    @define-color card_bg_color #{{base01-hex}};
    @define-color card_fg_color #{{base05-hex}};
    @define-color card_shade_color rgba(0, 0, 0, 0.07);
    @define-color dialog_bg_color #{{base01-hex}};
    @define-color dialog_fg_color #{{base05-hex}};
    @define-color popover_bg_color #{{base01-hex}};
    @define-color popover_fg_color #{{base05-hex}};
    @define-color popover_shade_color rgba(0, 0, 0, 0.07);
    @define-color shade_color rgba(0, 0, 0, 0.07);
    @define-color scrollbar_outline_color #{{base02-hex}};
    @define-color blue_1 #{{base0D-hex}};
    @define-color blue_2 #{{base0D-hex}};
    @define-color blue_3 #{{base0D-hex}};
    @define-color blue_4 #{{base0D-hex}};
    @define-color blue_5 #{{base0D-hex}};
    @define-color green_1 #{{base0B-hex}};
    @define-color green_2 #{{base0B-hex}};
    @define-color green_3 #{{base0B-hex}};
    @define-color green_4 #{{base0B-hex}};
    @define-color green_5 #{{base0B-hex}};
    @define-color yellow_1 #{{base0A-hex}};
    @define-color yellow_2 #{{base0A-hex}};
    @define-color yellow_3 #{{base0A-hex}};
    @define-color yellow_4 #{{base0A-hex}};
    @define-color yellow_5 #{{base0A-hex}};
    @define-color orange_1 #{{base09-hex}};
    @define-color orange_2 #{{base09-hex}};
    @define-color orange_3 #{{base09-hex}};
    @define-color orange_4 #{{base09-hex}};
    @define-color orange_5 #{{base09-hex}};
    @define-color red_1 #{{base08-hex}};
    @define-color red_2 #{{base08-hex}};
    @define-color red_3 #{{base08-hex}};
    @define-color red_4 #{{base08-hex}};
    @define-color red_5 #{{base08-hex}};
    @define-color purple_1 #{{base0E-hex}};
    @define-color purple_2 #{{base0E-hex}};
    @define-color purple_3 #{{base0E-hex}};
    @define-color purple_4 #{{base0E-hex}};
    @define-color purple_5 #{{base0E-hex}};
    @define-color brown_1 #{{base0F-hex}};
    @define-color brown_2 #{{base0F-hex}};
    @define-color brown_3 #{{base0F-hex}};
    @define-color brown_4 #{{base0F-hex}};
    @define-color brown_5 #{{base0F-hex}};
    @define-color light_1 #{{base05-hex}};
    @define-color light_2 #{{base05-hex}};
    @define-color light_3 #{{base05-hex}};
    @define-color light_4 #{{base05-hex}};
    @define-color light_5 #{{base05-hex}};
    @define-color dark_1 #{{base05-hex}};
    @define-color dark_2 #{{base05-hex}};
    @define-color dark_3 #{{base05-hex}};
    @define-color dark_4 #{{base05-hex}};
    @define-color dark_5 #{{base05-hex}};
  '';
  gtkCss =
    lib.replaceStrings
      [
        "{{base00-hex}}"
        "{{base01-hex}}"
        "{{base02-hex}}"
        "{{base05-hex}}"
        "{{base08-hex}}"
        "{{base09-hex}}"
        "{{base0A-hex}}"
        "{{base0B-hex}}"
        "{{base0C-hex}}"
        "{{base0D-hex}}"
        "{{base0E-hex}}"
        "{{base0F-hex}}"
        "{{base01-dec-r}}"
        "{{base01-dec-g}}"
        "{{base01-dec-b}}"
      ]
      (
        map hex [
          "base00"
          "base01"
          "base02"
          "base05"
          "base08"
          "base09"
          "base0A"
          "base0B"
          "base0C"
          "base0D"
          "base0E"
          "base0F"
        ]
        ++ [
          (decChannel (builtins.substring 0 2 base01Hex))
          (decChannel (builtins.substring 2 2 base01Hex))
          (decChannel (builtins.substring 4 2 base01Hex))
        ]
      )
      gtkTemplate
    # HM appended `extraCss` (default "") with `echo`, adding a newline.
    + "\n";

  gtkCssFile = pkgs.writeText "gtk.css" gtkCss;

  # HM stylix gtk target flatpakSupport: flattened theme with the stylix
  # CSS appended, installed as ~/.themes/adw-gtk3. NOTE: its companion
  # flatpak override (services.flatpak.overrides.global) cannot be set
  # through the homeEnv schema; see the return notes for migration.
  flattenedGtkTheme = pkgs.stdenvNoCC.mkDerivation {
    name = "flattenedGtkTheme";
    src = "${gtkThemePackage}/share/themes/${gtkThemeName}";
    installPhase = ''
      cp --recursive . $out
      cat ${gtkCssFile} | tee --append $out/gtk-{3,4}.0/gtk.css
    '';
  };

  # HM home.pointerCursor dotIcons output (X11 default cursor fallback).
  dotIconsText = ''
    [Icon Theme]
    Name=Default
    Comment=Default Cursor Theme
    Inherits=${cursorName}
  '';
in
lib.optionalAttrs enabled {
  packages = [
    cursorPackage
    gtkThemePackage
  ];

  files = {
    ".config/bat/themes/base16-stylix.tmTheme".text = batTheme;
    ".config/gtk-3.0/gtk.css".source = gtkCssFile;
    ".config/gtk-4.0/gtk.css".source = gtkCssFile;
    ".themes/adw-gtk3".source = flattenedGtkTheme;
    ".icons/default/index.theme".text = dotIconsText;
    ".local/share/icons/default/index.theme".text = dotIconsText;
  };

  # Was set by HM home.pointerCursor (x11/gtk). XCURSOR_SIZE is also
  # exported system-wide by the NixOS stylix cursor module.
  sessionVariables = {
    XCURSOR_THEME = cursorName;
    XCURSOR_SIZE = toString cursorSize;
  };

  systemdUserServices = { };
  dconf = { };

  stylixNixos = {
    polarity = "dark";

    fonts = {
      serif = {
        name = "Iosevka";
        package = pkgs.iosevka;
      };
      sansSerif = {
        name = "Iosevka";
        package = pkgs.iosevka;
      };
      monospace = {
        name = "Iosevka";
        package = pkgs.iosevka;
      };
    };

    cursor = {
      package = cursorPackage;
      name = cursorName;
      size = cursorSize;
    };

    # Only targets that exist in the NixOS stylix module
    # (modules/<target>/nixos.nix in the stylix store source) may be
    # listed here; HM-only targets (bat, fzf, firefox, alacritty,
    # wayprompt, fuzzel, waybar, btop, mako, rofi, zathura, kde, ...)
    # have no NixOS option and must not be set. Everything not
    # explicitly enabled is disabled to keep stylix.autoEnable from
    # silently enabling system-wide targets (e.g. chromium) that
    # were off in the HM baseline.
    targets = {
      # NixOS gtk target: programs.dconf.enable = true.
      gtk.enable = true;
      # Shared fontconfig target: fonts.fontconfig.defaultFonts from
      # stylix.fonts (HM set the same defaults, but HM
      # fonts.fontconfig.enable was false so no conf file existed;
      # on NixOS this now applies system-wide).
      fontconfig.enable = true;
      # fonts.packages = stylix.fonts.packages (system-wide).
      font-packages.enable = true;
      # console.colors from the palette.
      console.enable = true;

      chromium.enable = false;
      feh.enable = false;
      fish.enable = false;
      glance.enable = false;
      gnome.enable = false;
      gnome-text-editor.enable = false;
      grub.enable = false;
      gtksourceview.enable = false;
      kmscon.enable = false;
      lightdm.enable = false;
      limine.enable = false;
      nixvim.enable = false;
      nvf.enable = false;
      plymouth.enable = false;
      # HM baseline: stylix.targets.qt.enable = false (plasma look
      # also mkForce-disables it); NixOS qt would set style=kvantum.
      qt.enable = false;
      regreet.enable = false;
      spicetify.enable = false;
    };
  };
}
