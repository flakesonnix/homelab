{
  lib,
  pkgs,
  toggles,
  stylixColors,
  osConfig,
  ...
}:
let
  homeDirectory = osConfig.users.users.lucy.home or "/home/lucy";

  # HM programs.opencode with mutableSettings = true, OpenCode 2, and
  # the stylix target enabled: cli = { theme.name = "stylix"; } only
  # (settings/tui were empty), so the generated CLI layer is exactly
  # this attrset plus HM's $schema. The session variable carries the
  # compact toJSON form, as HM's OPENCODE_CLI_CONFIG_CONTENT did.
  cliConfig = {
    "$schema" = "https://opencode.ai/v2/cli.json";
    theme.name = "stylix";
  };

  jsonFormat = pkgs.formats.json { };

  # Stylix opencode target theme (stylix modules/opencode/hm.nix):
  # programs.opencode.themes.stylix = { theme = { ... } }, rendered by
  # HM with the theme.json $schema added.
  stylixTheme = {
    "$schema" = "https://opencode.ai/theme.json";
    theme = {
      accent = {
        dark = stylixColors.base0F;
        light = stylixColors.base07;
      };
      background = {
        dark = stylixColors.base00;
        light = stylixColors.base06;
      };
      backgroundElement = {
        dark = stylixColors.base01;
        light = stylixColors.base04;
      };
      backgroundPanel = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      border = {
        dark = stylixColors.base02;
        light = stylixColors.base03;
      };
      borderActive = {
        dark = stylixColors.base03;
        light = stylixColors.base02;
      };
      borderSubtle = {
        dark = stylixColors.base02;
        light = stylixColors.base03;
      };
      diffAdded = {
        dark = stylixColors.base0B;
        light = stylixColors.base0B;
      };
      diffAddedBg = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      diffAddedLineNumberBg = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      diffContext = {
        dark = stylixColors.base03;
        light = stylixColors.base03;
      };
      diffContextBg = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      diffHighlightAdded = {
        dark = stylixColors.base0B;
        light = stylixColors.base0B;
      };
      diffHighlightRemoved = {
        dark = stylixColors.base08;
        light = stylixColors.base08;
      };
      diffHunkHeader = {
        dark = stylixColors.base03;
        light = stylixColors.base03;
      };
      diffLineNumber = {
        dark = stylixColors.base03;
        light = stylixColors.base04;
      };
      diffRemoved = {
        dark = stylixColors.base08;
        light = stylixColors.base08;
      };
      diffRemovedBg = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      diffRemovedLineNumberBg = {
        dark = stylixColors.base01;
        light = stylixColors.base05;
      };
      error = {
        dark = stylixColors.base08;
        light = stylixColors.base08;
      };
      info = {
        dark = stylixColors.base0C;
        light = stylixColors.base0F;
      };
      markdownBlockQuote = {
        dark = stylixColors.base03;
        light = stylixColors.base01;
      };
      markdownCode = {
        dark = stylixColors.base0B;
        light = stylixColors.base0B;
      };
      markdownCodeBlock = {
        dark = stylixColors.base01;
        light = stylixColors.base00;
      };
      markdownEmph = {
        dark = stylixColors.base0A;
        light = stylixColors.base09;
      };
      markdownHeading = {
        dark = stylixColors.base0E;
        light = stylixColors.base0F;
      };
      markdownHorizontalRule = {
        dark = stylixColors.base04;
        light = stylixColors.base03;
      };
      markdownImage = {
        dark = stylixColors.base0D;
        light = stylixColors.base0D;
      };
      markdownImageText = {
        dark = stylixColors.base0C;
        light = stylixColors.base07;
      };
      markdownLink = {
        dark = stylixColors.base0D;
        light = stylixColors.base0D;
      };
      markdownLinkText = {
        dark = stylixColors.base0C;
        light = stylixColors.base07;
      };
      markdownListEnumeration = {
        dark = stylixColors.base0C;
        light = stylixColors.base07;
      };
      markdownListItem = {
        dark = stylixColors.base0D;
        light = stylixColors.base0F;
      };
      markdownStrong = {
        dark = stylixColors.base09;
        light = stylixColors.base0A;
      };
      markdownText = {
        dark = stylixColors.base05;
        light = stylixColors.base00;
      };
      primary = {
        dark = stylixColors.base0D;
        light = stylixColors.base0F;
      };
      secondary = {
        dark = stylixColors.base0E;
        light = stylixColors.base0D;
      };
      success = {
        dark = stylixColors.base0B;
        light = stylixColors.base0B;
      };
      syntaxComment = {
        dark = stylixColors.base04;
        light = stylixColors.base03;
      };
      syntaxFunction = {
        dark = stylixColors.base0D;
        light = stylixColors.base0C;
      };
      syntaxKeyword = {
        dark = stylixColors.base0E;
        light = stylixColors.base0D;
      };
      syntaxNumber = {
        dark = stylixColors.base09;
        light = stylixColors.base0E;
      };
      syntaxOperator = {
        dark = stylixColors.base0C;
        light = stylixColors.base0D;
      };
      syntaxPunctuation = {
        dark = stylixColors.base05;
        light = stylixColors.base00;
      };
      syntaxString = {
        dark = stylixColors.base0B;
        light = stylixColors.base0B;
      };
      syntaxType = {
        dark = stylixColors.base0A;
        light = stylixColors.base07;
      };
      syntaxVariable = {
        dark = stylixColors.base07;
        light = stylixColors.base07;
      };
      text = {
        dark = stylixColors.base05;
        light = stylixColors.base00;
      };
      textMuted = {
        dark = stylixColors.base04;
        light = stylixColors.base01;
      };
      warning = {
        dark = stylixColors.base0A;
        light = stylixColors.base0A;
      };
    };
  };
in
# validateFiles.cli (check-jsonschema against the package cli schema)
# is dropped: homeEnv has no validation step.
lib.optionalAttrs (toggles.opencode.enable or false) {
  packages = [ pkgs.opencode ];

  files = {
    ".config/opencode/home-manager-cli.json" = {
      source = jsonFormat.generate "opencode-cli.json" cliConfig;
      mode = "copy";
    };
    ".config/opencode/themes/stylix.json" = {
      source = jsonFormat.generate "opencode-stylix.json" stylixTheme;
      mode = "copy";
    };
  };

  sessionVariables.OPENCODE_CLI_CONFIG_CONTENT = builtins.toJSON cliConfig;

  # Verbatim from the pre-conversion programs.bash.initExtra block
  # (the zsh.initContent twin is dropped: zsh is disabled).
  bashrcExtra = ''
    export PATH="${homeDirectory}/.opencode/bin:$PATH"
    export PATH="$(npm prefix -g)/bin:$PATH"
  '';
}
