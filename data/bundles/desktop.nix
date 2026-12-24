{
  meta = {
    description = "Desktop GUI apps, stylix, and flatpak desktop integrations";
    targets = [ "home" ];
  };

  programs = {
    # dwl brings its own bar, launcher and notifications; these stay as
    # modules but are disabled. Only the GTK/dconf theme applies to dwl apps.
    dunst.enable = false;
    eww.enable = false;
    firefox.enable = true;
    gnomeTheme.enable = true;
    gnomeShell.enable = false;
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
    "teamspeak6-client"
  ];

  services.flatpak = {
    enable = true;
    # No managed packages: com.teamspeak.TeamSpeak moved to the native
    # teamspeak6-client package (see packageToggles). Flathub's pinned
    # 6.0.0-beta5.2 tarball was removed upstream (404), which made
    # flatpak-managed-install fail on every activation and block switch.
    packages = [ ];
    # A dead upstream URL must not retry every 60s forever.
    restartOnFailure.exponentialBackoff.enable = true;
  };
}
