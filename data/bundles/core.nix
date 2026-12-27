{
  meta = {
    description = "Base shell, editor, SSH, and Nix workflow configuration";
    targets = [ "home" ];
  };

  programs = {
    bash.enable = true;
    git.enable = true;
    neovim.enable = true;
    bat.enable = true;
    fzf.enable = true;
    ssh.enable = true;
    opencode.enable = true;
    nh.enable = true;
  };

  packageToggles = [
    "comma"
    "manix"
    "nix-output-monitor"
  ];

  # NOTE: home.username/homeDirectory/stateVersion/pointerCursor and
  # nix.settings.experimental-features used to live here but were
  # silently ignored by homeEnv (real values: profiles/base.nix
  # stateVersion, modules/home/stylix.nix cursor, nix-settings.nix).
}
