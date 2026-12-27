{
  lib,
  config,
  pkgs,
  ...
}:
{
  options = {
    lucy.base = {
      enable = lib.mkEnableOption "Base configuration shared across all hosts";
      isServer = lib.mkEnableOption "Server mode (no desktop apps)";
      timezone = lib.mkOption {
        type = lib.types.str;
        default = "Europe/Berlin";
        description = "Timezone";
      };
      locale = lib.mkOption {
        type = lib.types.str;
        default = "en_US.UTF-8";
        description = "Default locale";
      };
      sshKey = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "SSH public keys for user authentication (one per line, with comment)";
      };
      initrdSshPort = lib.mkOption {
        type = lib.types.int;
        default = 2222;
        description = "Port for SSH access during initrd unlock";
      };
    };

    lucy.topology = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Metadata for nix-topology rendering (icon, hardware.info, deviceType)";
    };
  };

  config = lib.mkIf config.lucy.base.enable {
    time.timeZone = config.lucy.base.timezone;

    i18n.defaultLocale = config.lucy.base.locale;

    i18n.extraLocaleSettings = {
      LC_ADDRESS = "de_DE.UTF-8";
      LC_IDENTIFICATION = "de_DE.UTF-8";
      LC_MEASUREMENT = "de_DE.UTF-8";
      LC_MONETARY = "de_DE.UTF-8";
      LC_NAME = "de_DE.UTF-8";
      LC_NUMERIC = "de_DE.UTF-8";
      LC_PAPER = "de_DE.UTF-8";
      LC_TELEPHONE = "de_DE.UTF-8";
      LC_TIME = "de_DE.UTF-8";
    };

    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        X11Forwarding = !config.lucy.base.isServer;
      };
    };

    security.sudo.enable = lib.mkDefault true;

    virtualisation.libvirtd = lib.mkIf (!config.lucy.base.isServer) {
      enable = true;
      onBoot = "ignore";
      onShutdown = "shutdown";
    };

    # virt-manager GUI client (polkit rules included). Local daemon on p53
    # (TPM present) + remote mireo via qemu+ssh://10.8.0.1/system.
    programs.virt-manager.enable = lib.mkIf (!config.lucy.base.isServer) true;

    environment.systemPackages = with pkgs; [
      (lib.mkIf (!config.lucy.base.isServer) virt-manager)
      (lib.mkIf (!config.lucy.base.isServer) virt-viewer)
      (lib.mkIf (!config.lucy.base.isServer) gnome-tweaks)
      wl-clipboard
    ];

    users.users.lucy.extraGroups = lib.mkIf (!config.lucy.base.isServer) [ "libvirtd" ];

    networking.firewall = {
      enable = true;
      allowedTCPPorts = [
        22
      ]
      # ADB wireless debugging range (desktop hosts). Deskflow's 24800
      # lives in deskflow.nix, gated on hq.deskflow.enable.
      ++ lib.optionals (!config.lucy.base.isServer) (lib.range 5555 5585);
      allowedUDPPorts = lib.optionals (!config.lucy.base.isServer) [
        5555
        5585
      ];
    };

    users.users.lucy.openssh.authorizedKeys.keys = config.lucy.base.sshKey;

    users.users.root.openssh.authorizedKeys.keys = config.lucy.base.sshKey;

    boot.initrd.network.ssh = {
      enable = true;
      port = config.lucy.base.initrdSshPort;
      hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
      authorizedKeys = config.users.users.root.openssh.authorizedKeys.keys;
    };
    boot.initrd.availableKernelModules = [
      "r8169"
      "e1000e"
    ];

    nix.settings.trusted-users = [
      "root"
      "lucy"
    ];
    nix.settings.require-sigs = false;

    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
    nix.optimise.automatic = true;

    services.openssh.settings.PermitRootLogin = "prohibit-password";

    security.run0-sudo-shim.enable = true;
    security.polkit.persistentAuthentication = lib.mkDefault true;

    boot.loader.efi.canTouchEfiVariables = true;
  };
}
