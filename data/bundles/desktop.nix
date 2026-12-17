{
  meta = {
    description = "Desktop GUI apps, stylix, and flatpak desktop integrations";
    targets = [ "home" ];
  };

  programs = {
    alacritty.enable = true;
    # dwl brings its own bar, launcher and notifications; these stay as
    # modules but are disabled. Only the GTK/dconf theme applies to dwl apps.
    dunst.enable = false;
    eww.enable = false;
    firefox.enable = true;
    fuzzel.enable = false;
    gnomeTheme.enable = true;
    gnomeShell.enable = false;
    niri.enable = false;
    rofi.enable = false;
    starship.enable = true;
    thunderbird.enable = true;
    vesktop.enable = true;
    virtManager.enable = true;
    waybar.enable = false;
    zathura.enable = true;
  };

  settings.stylix = {
    enable = true;
    targets.alacritty.enable = false;
  };

  packageToggles = [
    "geist-mono"
    "nautilus"
  ];

  services.flatpak = {
    enable = true;
    packages = [
      "com.teamspeak.TeamSpeak"
    ];
  };
}
