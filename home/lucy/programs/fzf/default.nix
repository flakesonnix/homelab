{
  lib,
  pkgs,
  wrappers,
  toggles,
  stylixColors,
  ...
}:
let
  wrappedFzf = wrappers.lib.wrapPackage {
    inherit pkgs;
    package = pkgs.fzf;
  };

  # Verbatim from the pre-conversion programs.fzf.defaultOptions.
  defaultOptions = [
    "--height 40%"
    "--border"
    "--preview 'bat --color=always {}'"
    "--preview-window right:60%:wrap"
    "--bind ctrl-/:toggle-preview"
    "--bind ctrl-u:half-page-up"
    "--bind ctrl-d:half-page-down"
    "--bind alt-j:preview-down"
    "--bind alt-k:preview-up"
  ];

  # Stylix fzf target palette (stylix modules/fzf/hm.nix), rendered the
  # way HM programs.fzf.colors was: "--color name:value,..." appended
  # to defaultOptions (attrNames are sorted by mapAttrsToList).
  colors = {
    bg = stylixColors.base00;
    "bg+" = stylixColors.base01;
    fg = stylixColors.base04;
    "fg+" = stylixColors.base06;
    header = stylixColors.base0D;
    hl = stylixColors.base0D;
    "hl+" = stylixColors.base0D;
    info = stylixColors.base0A;
    marker = stylixColors.base0C;
    pointer = stylixColors.base0C;
    prompt = stylixColors.base0A;
    spinner = stylixColors.base0C;
  };
in
lib.optionalAttrs (toggles.fzf.enable or false) {
  packages = [ wrappedFzf ];

  sessionVariables.FZF_DEFAULT_OPTS = lib.concatStringsSep " " (
    defaultOptions
    ++ [
      "--color ${lib.concatStringsSep "," (lib.mapAttrsToList (name: value: "${name}:${value}") colors)}"
    ]
  );

  # HM programs.fzf bash integration (mkOrder 200 snippet; the bash
  # widget env vars were all unset, so no exports preceded the sources).
  # HM's zsh integration (initContent, order 910) is intentionally not
  # replicated: zsh is disabled (shell.nix programs.zsh.enable =
  # mkDefault false) and homeEnv generates no .zshrc.
  bashrcExtra = ''
    if [[ :$SHELLOPTS: =~ :(vi|emacs): ]]; then
      source ${wrappedFzf}/share/fzf/key-bindings.bash
      source ${wrappedFzf}/share/fzf/completion.bash
    fi
  '';
}
