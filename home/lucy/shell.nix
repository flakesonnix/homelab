{
  config,
  pkgs,
  lib,
  frameworkLib,
  ...
}:
let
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
in
{
  # Stays HM, no faithful wrappers conversion: programs.bash.* is rendered
  # by HM into ~/.bashrc/~/.profile, initExtra sources the HM-generated
  # hm-session-vars.sh, home.sessionVariables feeds that machinery, and
  # programs.zsh.enable=mkDefault false is an HM priority guard. Upstream
  # wrappers has no bash module (only zsh, disabled here); wrapping
  # bashInteractive with no flags/env is a no-op exec shim and SHELL below
  # already points at bashInteractive directly.
  config = lib.mkIf config.programs.bash.enable {
    programs.bash = {
      enableCompletion = true;
      historyControl = [
        "ignoreboth"
        "erasedups"
      ];
      historyFileSize = 50000;
      historySize = 10000;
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
        nix-update = "nix flake update";
        nix-rebuild = "sudo nixos-rebuild switch --flake .#p53";
      };
      initExtra = ''
        # Session vars (OLLAMA_HOST etc.) also in non-login interactive
        # shells; login shells already get them via ~/.profile.
        [ -r "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh" ] \
          && . "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh"
        shopt -s autocd checkwinsize cmdhist globstar histappend
        bind 'set completion-ignore-case on'
        bind 'set show-all-if-ambiguous on'
        ${bashPrompt}
      '';
    };

    programs.zsh.enable = lib.mkDefault false;

    home.sessionVariables = {
      SHELL = "${pkgs.bashInteractive}/bin/bash";
      EDITOR = lib.mkForce "${pkgs.neovim}/bin/nvim";
      VISUAL = lib.mkForce "${pkgs.neovim}/bin/nvim";
      # Ollama client on p53 talks to mireo's GPU daemon (GTX 1070,
      # LAN-only br0:11434, see hosts/mireo/gpu.nix) instead of the
      # local p53 service, which stays on 127.0.0.1:11434 — unset
      # OLLAMA_HOST (or set it to 127.0.0.1:11434) to use that again,
      # e.g. when away from the home LAN.
      OLLAMA_HOST = "http://10.8.0.1:11434";
    };
  };
}
