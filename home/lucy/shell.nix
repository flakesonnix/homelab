{
  lib,
  pkgs,
  toggles,
  osConfig,
  ...
}:
let
  bashEnabled = (toggles.bash or { }).enable or false;
  starshipEnabled = (toggles.starship or { }).enable or false;

  # Option values from the pre-conversion programs.bash config, plus the
  # HM defaults for options it did not set (shellOptions). Generation below
  # replicates modules/programs/bash.nix of the HM checkout byte-for-byte
  # in behavior.
  shellAliases = {
    # neofetch ist upstream entfernt; hyfetch liefert neowofetch als Nachfolger mit.
    neofetch = "neowofetch";
    ls = "ls --color=auto -F";
    ll = "ls -lah";
    la = "ls -A";
    grep = "grep --color=auto";
    rebuild = "sudo nixos-rebuild switch --flake ~/Documents/dotfiles#p53";
    uds = "df -h";
    umc = "free -m";
    specs = "hyfetch";
    nix-clean = "nix-collect-garbage -d";
    # nix-output-monitor (`nom`, via core bundle): interactive wrappers
    # for everything nom 2.x supports (`nom --help`). Plain `nix build`,
    # `nix shell`, ... stay untouched: shadowing the `nix` binary would
    # break stdout capture (e.g. `--print-out-paths`), and scripts,
    # just recipes and CI never see shell aliases anyway. `rebuild` /
    # `nix-rebuild` (sudo nixos-rebuild) and `nix-clean` deliberately
    # stay plain: nom has no nixos-rebuild wrapper, and GC output is
    # not a build log. `nix run` also has no nom wrapper.
    nix-build = "nom-build";
    nix-shell = "nom-shell";
    nbuild = "nom build";
    nshell = "nom shell";
    ndevelop = "nom develop";
    ncopy = "nom copy";
    nflake = "nom flake";
    nix-update = "nom flake update";
    nix-rebuild = "sudo nixos-rebuild switch --flake .#p53";
  };
  shellOptions = [
    "histappend"
    "extglob"
    "globstar"
    "checkjobs"
  ];
  historyFileSize = 50000;
  historySize = 10000;
  historyControl = [
    "ignoreboth"
    "erasedups"
  ];

  aliasesStr = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (k: v: "alias -- ${k}=${lib.escapeShellArg v}") shellAliases
  );

  shoptsStr =
    let
      switch = v: if lib.hasPrefix "-" v then "-u" else "-s";
    in
    lib.concatStringsSep "\n" (map (v: "shopt ${switch v} ${lib.removePrefix "-" v}") shellOptions);

  historyControlStr = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (n: v: "${n}=${v}") (
      lib.optionalAttrs (historyFileSize != null) {
        HISTFILESIZE = toString historyFileSize;
      }
      // lib.optionalAttrs (historySize != null) {
        HISTSIZE = toString historySize;
      }
      // lib.optionalAttrs (historyControl != [ ]) {
        HISTCONTROL = lib.concatStringsSep ":" historyControl;
      }
    )
  );

  bashPrompt = ''
    __lucy_git_branch() {
      local branch
      branch=$(git branch --show-current 2>/dev/null) || return
      [ -n "$branch" ] && printf ' [%s]' "$branch"
    }

    __lucy_prompt() {
      local exit_code=$?
      local reset='\[\e[0m\]'
      local pink='\[\e[38;5;213m\]'
      local purple='\[\e[38;5;177m\]'
      local blue='\[\e[38;5;111m\]'
      local red='\[\e[38;5;203m\]'
      local status=""

      if [ "$exit_code" -ne 0 ]; then
        status=" ''${red}[$exit_code]"
      fi

      PS1="''${pink}┌─[''${purple}\u@\h''${pink}]─[''${blue}\w''${pink}]$(__lucy_git_branch)$status''${reset}\n''${pink}└─❯ ''${reset}"
    }

    PROMPT_COMMAND=__lucy_prompt
  '';

  # HM merged programs.bash.initExtra by mkOrder: bash-completion at order
  # 100 (enableCompletion = true), this config's initExtra at the default
  # order, starship's bash integration at order 1900.
  completionInit = ''
    if [[ ! -v BASH_COMPLETION_VERSINFO ]]; then
      . "${pkgs.bash-completion}/etc/profile.d/bash_completion.sh"
    fi
  '';

  userInitExtra = ''
    # Session vars (OLLAMA_HOST etc.) also in non-login interactive
    # shells; login shells already get them via ~/.profile.
    [ -r "$HOME/.local/state/home-env/session-vars.sh" ] \
      && . "$HOME/.local/state/home-env/session-vars.sh"
    shopt -s autocd checkwinsize cmdhist globstar histappend
    bind 'set completion-ignore-case on'
    bind 'set show-all-if-ambiguous on'
    ${bashPrompt}
  '';

  starshipInit = lib.optionalString starshipEnabled ''
    if [[ "$TERM" != "dumb" && "$TERM" != "linux" ]]; then
      eval "$(${lib.getExe pkgs.starship} init bash --print-full-init)"
    fi
  '';

  initExtra = lib.concatStringsSep "\n" (
    lib.filter (s: s != "") [
      completionInit
      userInitExtra
      starshipInit
    ]
  );
in
lib.optionalAttrs bashEnabled {
  # HM programs.bash installed cfg.package (default bashInteractive);
  # HM programs.starship added pkgs.starship.
  packages = [ pkgs.bashInteractive ] ++ lib.optional starshipEnabled pkgs.starship;

  files.".bash_profile".text = ''
    # include .profile if it exists
    [[ -f ~/.profile ]] && . ~/.profile

    # include .bashrc if it exists
    [[ -f ~/.bashrc ]] && . ~/.bashrc
  '';

  sessionVariables = {
    SHELL = "${pkgs.bashInteractive}/bin/bash";
    # EDITOR/VISUAL live in editor.nix (wrapped neovim with the full
    # LSP/formatter PATH suffix — the plain pkgs binary loses them).
    # Ollama client on p53 talks to mireo's GPU daemon (GTX 1070,
    # LAN-only br0:11434, see hosts/mireo/gpu.nix) instead of the
    # local p53 service, which stays on 127.0.0.1:11434 — unset
    # OLLAMA_HOST (or set it to 127.0.0.1:11434) to use that again,
    # e.g. when away from the home LAN.
    OLLAMA_HOST = "http://10.8.0.1:11434";
  }
  # HM programs.starship exported STARSHIP_CONFIG unconditionally when
  # enabled (no config file is generated: no settings/presets configured).
  // lib.optionalAttrs starshipEnabled {
    STARSHIP_CONFIG = "${
      lib.attrByPath [ "users" "users" "lucy" "home" ] "/home/lucy" osConfig
    }/.config/starship.toml";
  };

  # HM ~/.bashrc: bashrcExtra (empty here; the aggregator appends other
  # subsystems' fragments after this text), interactive guard, history,
  # shopt, aliases, then the ordered initExtra.
  bashrcBase = ''
    # Commands that should be applied only for interactive shells.
    [[ $- == *i* ]] || return

    ${historyControlStr}

    ${shoptsStr}

    ${aliasesStr}

    ${initExtra}
  '';

  # HM ~/.profile sourced hm-session-vars.sh from the session-variables
  # package, followed by programs.bash.sessionVariables (unset) and
  # profileExtra (unset).
  profileBase = ''
    [ -r "$HOME/.local/state/home-env/session-vars.sh" ] && . "$HOME/.local/state/home-env/session-vars.sh"
  '';

  bashrcExtra = "";
  profileExtra = "";
}
