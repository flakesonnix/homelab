{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.plasma;
  mac = cfg.macos;
in
{
  # The macOS profile ships Inter; reuse the fonts flag (and its module,
  # inert while off, deduplicated by path) instead of a second copy in
  # fonts.packages.
  imports = [ ./fonts.nix ];

  options = {
    lucy.plasma = {
      enable = lib.mkEnableOption "KDE Plasma 6 desktop (parallel zu Niri, per Display-Manager wählbar)";
      displayManager = lib.mkOption {
        type = lib.types.enum [
          "greetd"
          "sddm"
        ];
        default = "greetd";
        description = "Login-Manager für Plasma/Niri. greetd+tuigreet (leicht) oder sddm (KDE-Standard, beide Sessions wählbar).";
      };

      # macOS-inspired profile: NixOS side (apps, session, icons). The
      # look itself is applied by modules/home/plasma.nix via plasma-manager,
      # which reads these same options from osConfig.
      macos = {
        enable = lib.mkEnableOption "macOS-inspired Plasma 6 profile";

        defaultSession = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Plasma als Default-Session statt der host-Session (z.B. dwl-scroll).";
        };

        theme = lib.mkOption {
          type = lib.types.enum [
            "dark"
            "light"
          ];
          default = "dark";
          description = "Farbschema des Profils.";
        };

        accent = lib.mkOption {
          type = lib.types.strMatching "^#[0-9a-fA-F]{6}$";
          default = "#0a84ff";
          description = "Akzentfarbe als Hex (#rrggbb).";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        services.xserver.enable = true;
        services.desktopManager.plasma6.enable = true;
        # Keep GDM's remembered session unless the host explicitly selects one.
        # Low priority so `services.displayManager.defaultSession` from the
        # host (e.g. dwl-scroll) keeps precedence under GDM.
        services.displayManager.defaultSession = lib.mkIf config.services.displayManager.gdm.enable (
          lib.mkOverride 900 null
        );

        # Stylix' Qt target exports QT_STYLE_OVERRIDE=kvantum globally, but
        # Kvantum is a Qt Widgets style, not a Qt Quick Controls style. Plasma's
        # QML components then fail to load and plasmashell crashes (black
        # screen). Breeze ships with Plasma and wins over that override. The
        # QQC2 style's module name is "org.kde.breeze" (qqc2-breeze-style);
        # plain "Breeze" is not installed and made every QML component in
        # plasmashell/KWin fail with `module "Breeze" is not installed`.
        environment.sessionVariables.QT_QUICK_CONTROLS_STYLE = "org.kde.breeze";

        programs.dconf.enable = true;
        services.gvfs.enable = true;
        # GNOME and Plasma otherwise provide conflicting mkDefault askpass paths.
        programs.ssh.askPassword = "${pkgs.kdePackages.ksshaskpass}/bin/ksshaskpass";
      }

      (lib.mkIf mac.enable {
        # Beats the host's plain `services.displayManager.defaultSession`
        # assignment (and nixpkgs' mkDefault "plasma"): the profile is an
        # explicit opt-in, so its session choice must win. dwl-scroll stays
        # installed and selectable in GDM.
        services.displayManager.defaultSession = lib.mkIf mac.defaultSession (lib.mkForce "plasma");

        # Explicit app set; nixpkgs' plasma6 module already installs most of
        # it, but pinning it here keeps the profile independent of its
        # optionalPackages list. kwallet-pam/kwalletmanager (incl. the
        # login/kde PAM stacks) are handled there and not duplicated;
        # kdeconnect-kde is installed via programs.kdeconnect.
        environment.systemPackages =
          (with pkgs.kdePackages; [
            dolphin
            konsole
            kate
            spectacle
            systemsettings
            plasma-systemmonitor
            krunner
            kdeplasma-addons
            plasma-browser-integration
            ark
            gwenview
            okular
            filelight
            kcalc
            kdialog
          ])
          ++ [ pkgs.whitesur-icon-theme ];

        # Installs kdeconnect-kde and opens the 1714-1764 firewall range.
        programs.kdeconnect.enable = true;
        hardware.graphics.enable = true;

        # mkDefault: a host that sets `lucy.fonts.inter = false` explicitly
        # still wins.
        lucy.fonts.inter = lib.mkDefault true;
      })

      (lib.mkIf (cfg.displayManager == "sddm") {
        services.displayManager.sddm = {
          enable = true;
          wayland.enable = true;
        };

        # Fingerprint login at the SDDM greeter (the GDM branch got
        # gdm-fingerprint automatically; SDDM's stack is the plain "sddm"
        # PAM service). Password remains the fallback module.
        security.pam.services.sddm.fprintAuth = true;

        # Only one greeter; do not enable Niri against an explicit host choice.
        services.displayManager.gdm.enable = lib.mkForce false;
        services.greetd.enable = lib.mkForce false;
        services.displayManager.defaultSession = if config.programs.niri.enable then "niri" else "plasma";
      })
    ]
  );
}
