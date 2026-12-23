{
  lib,
  config,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.stylix.enable {
    home.pointerCursor.package = lib.mkDefault (
      pkgs.callPackage ../../home/lucy/cursors/default.nix { }
    );
    stylix = {
      polarity = lib.mkDefault "dark";
      fonts = {
        serif = {
          name = "Iosevka";
          package = pkgs.iosevka;
        };
        sansSerif = {
          name = "Iosevka";
          package = pkgs.iosevka;
        };
        monospace = {
          name = "Iosevka";
          package = pkgs.iosevka;
        };
      };
      targets = {
        # fuzzel config comes from the lassulus wrapper (programs/fuzzel.nix);
        # keep stylix from also writing inert HM programs.fuzzel settings.
        fuzzel.enable = false;
        # waybar config+style come from the lassulus wrapper (waybar.nix).
        waybar.enable = false;
        alacritty.enable = false;
        gtk.enable = true;
        bat.enable = true;
        # btop theme is replicated inside the wrapper (programs/btop.nix).
        btop.enable = false;
        fzf.enable = true;
        mako.enable = false;
        rofi.enable = false;
        zathura.enable = false;
        firefox.enable = true;
      };
    };

    gtk = {
      enable = true;
    };

    home.activation.removeLegacyKvantumSymlink = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
      kvantum_dir="$HOME/.config/Kvantum/Base16Kvantum"

      if [ -L "$kvantum_dir" ]; then
        run rm -f "$kvantum_dir"
      fi
    '';

    # Fontconfig's per-directory cache does not reliably invalidate when
    # ~/.nix-profile is atomically retargeted at a new generation, so it
    # kept pointing Inter at a deleted profile path (cairo "file not
    # found", tofu boxes in GTK apps such as pwvucontrol). Drop the user
    # cache after linking; fontconfig rebuilds it on next use.
    home.activation.clearFontconfigCache = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      if [ -d "$HOME/.cache/fontconfig" ]; then
        run rm -rf "$HOME/.cache/fontconfig"
      fi
    '';
  };
}
