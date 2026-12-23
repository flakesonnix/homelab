{
  lib,
  config,
  ...
}:
{
  imports = [
    ../modules/nixos
  ];

  config = {
    environment.sessionVariables = {
      EDITOR = "vim";
      VISUAL = "vim";
    };

    i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

    nixpkgs.config.allowUnfree = true;

    services.printing.enable = lib.mkDefault (!config.lucy.base.isServer);

    security.rtkit.enable = lib.mkDefault (!config.lucy.base.isServer);

    programs.gnupg.agent = {
      enable = true;
      enableSSHSupport = true;
    };

    # POSIX group also published via LLDAP (retained for smolkitten SSSD).
    # lucy keeps her host-local uid (renumbering would orphan existing
    # file ownership); natasha/test keep their stable former directory IDs.
    users.groups.linux-users.gid = 20000;

    users.users.lucy = {
      isNormalUser = true;
      description = "Lucy";
      extraGroups = [
        "linux-users"
        "networkmanager"
        "wheel"
      ];
    };

    users.users.natasha = {
      uid = 20002;
      isNormalUser = true;
      description = "Natasha";
      extraGroups = [ "linux-users" ];
    };

    users.users.test = {
      uid = 20003;
      isNormalUser = true;
      description = "Test User";
      extraGroups = [ "linux-users" ];
    };

    system.stateVersion = lib.mkDefault "25.11";
  };
}
