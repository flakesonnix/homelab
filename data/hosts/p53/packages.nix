{
  pkgs,
  wrappers,
  ...
}:
let
  hyfetch-wrapped = wrappers.lib.wrapPackage {
    inherit pkgs;
    package = pkgs.hyfetch;
    flags = {
      "-p" = "transgender";
    };
  };
in
{
  # alacritty/zathura/fzf/bat/vesktop/thunderbird are provided as wrappers
  # via homeEnv (modules/nixos/home-env.nix) — bare duplicates removed here
  # would collide in the per-user profile.
  basePackages = with pkgs; [
    emacs-pgtk
    mcp-nixos
    vlc
    p7zip
    deskflow
    keepassxc
    nodejs_22
    ausweisapp
    kdePackages.kdenlive
    ani-cli
    scdl
    nicotine-plus
    age
    cloc
  ];

  systemPackages = [
    hyfetch-wrapped
    pkgs.fastfetch
    pkgs.attic-client
  ];

  fontPackages = with pkgs; [
    hack-font
    nerd-fonts.hack
    font-awesome
  ];
}
