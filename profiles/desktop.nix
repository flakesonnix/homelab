{
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./base.nix
  ];

  services.xserver.xkb = {
    layout = lib.mkDefault "us";
    variant = "";
  };

  fonts.packages = with pkgs; [
    iosevka
    nerd-fonts.symbols-only
    noto-fonts-color-emoji
  ];
  # Explicit defaultFonts on top of stylix's: adds the Symbols Nerd
  # Font Mono icon fallback to monospace (stylix defaults to Hack/Noto
  # Sans Mono there). Duplicate Iosevka heads from the merge are
  # harmless; tests/desktop-regressions.nix pins this shape.
  fonts.fontconfig.defaultFonts = {
    serif = [ "Iosevka" ];
    sansSerif = [ "Iosevka" ];
    monospace = [
      "Iosevka"
      "Symbols Nerd Font Mono"
    ];
    emoji = [ "Noto Color Emoji" ];
  };

  services.pipewire = {
    enable = lib.mkDefault true;
    alsa.enable = lib.mkDefault true;
    alsa.support32Bit = true;
    pulse.enable = lib.mkDefault true;
    # WP's stream-props restore snapshots channelVolumes=[0,0] at stream
    # creation and reapplies it -> capture (and some playback) streams
    # are digitally silent. Keep streams at their client volume instead.
    wireplumber.configPackages = [
      (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/99-no-stream-restore.conf" ''
        wireplumber.settings = {
          "node.stream.restore-props" = false
        }
      '')
    ];
  };
}
