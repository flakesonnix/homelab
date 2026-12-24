{ pkgs }: {
  geist-mono = {
    description = "GeistMono Nerd Font (terminal/editor)";
    targets = [ "home" ];
    packages.home = [ pkgs.nerd-fonts.geist-mono ];
    tags = [
      "desktop"
      "fonts"
    ];
  };

  nautilus = {
    description = "Nautilus file manager";
    targets = [ "home" ];
    packages.home = [ pkgs.nautilus ];
    tags = [
      "desktop"
      "files"
    ];
  };

  comma = {
    description = "comma (run programs without installing)";
    targets = [ "home" ];
    packages.home = [ pkgs.comma ];
    tags = [
      "cli"
      "nix"
    ];
  };

  manix = {
    description = "manix option and API search";
    targets = [ "home" ];
    packages.home = [ pkgs.manix ];
    tags = [
      "cli"
      "nix"
    ];
  };

  nix-output-monitor = {
    description = "nix-output-monitor build UI";
    targets = [ "home" ];
    packages.home = [ pkgs.nix-output-monitor ];
    tags = [
      "cli"
      "nix"
    ];
  };

  teamspeak6-client = {
    description = "TeamSpeak 6 client (native; nixpkgs pins 6.0.0-beta5.2 whose upstream tarball was removed, hence the beta5.3 override)";
    targets = [ "home" ];
    packages.home = [
      (pkgs.teamspeak6-client.overrideAttrs (old: {
        version = "6.0.0-beta5.3";
        src = pkgs.fetchurl {
          url = "https://files.teamspeak-services.com/pre_releases/client/6.0.0-beta5.3/teamspeak-client.tar.xz";
          hash = "sha256-huSjPe8suSKbhvvaNLsRKYVfu76YcM6oIUGZFL83jTU=";
        };
      }))
    ];
    tags = [
      "desktop"
      "chat"
      "voip"
    ];
  };

  android-studio = {
    description = "Android Studio";
    targets = [ "home" ];
    packages.home = [ pkgs.android-studio ];
    tags = [
      "dev"
      "android"
    ];
  };
}
