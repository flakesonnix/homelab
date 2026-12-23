{
  lib,
  pkgs,
  toggles,
  ...
}:
let
  # Same blocks as the former HM `programs.ssh.settings`
  # (enableDefaultConfig = false: no HM defaults beyond these).
  settings = {
    "*" = {
      ForwardAgent = false;
      AddKeysToAgent = "no";
      Compression = false;
      ServerAliveInterval = 60;
      ServerAliveCountMax = 3;
      HashKnownHosts = false;
      UserKnownHostsFile = "~/.ssh/known_hosts";
      ControlMaster = "auto";
      ControlPath = "~/.ssh/sockets/%r@%h-%p";
      ControlPersist = "10m";
    };
    "github.com" = {
      HostName = "github.com";
      IdentityFile = "~/.ssh/lucy_git";
      HashKnownHosts = true;
      AddKeysToAgent = "yes";
    };
    "gitlab.com" = {
      HostName = "gitlab.com";
      IdentityFile = "~/.ssh/lucy_git";
    };
    "sr.ht" = {
      HostName = "sr.ht";
      IdentityFile = "~/.ssh/lucy_git";
    };
  };

  # Mirrors HM modules/programs/ssh.nix rendering for these settings:
  # matchBlockStr writes `Host <name>` then one `  <Key> <value>` line per
  # option in attrNames (alphabetical) order (sshDirectiveStr, indent "  "),
  # bool rendered yes/no (renderValue); specific blocks (DAG topoSort with
  # no dependencies = alphabetical) come first, "*" is appended last;
  # blocks joined by a blank line, file ends with a single "\n".
  # (UserKnownHostsFile is a space-list directive in HM; a scalar renders
  # identically. No extraOptions/extraConfig/includes/overrides were set.)
  renderValue = value: if lib.isBool value then (if value then "yes" else "no") else toString value;
  renderBlock =
    name: block:
    lib.concatStringsSep "\n" (
      [ "Host ${name}" ] ++ lib.mapAttrsToList (key: value: "  ${key} ${renderValue value}") block
    );
  orderedBlocks =
    lib.filter (name: name != "*") (lib.attrNames settings) ++ lib.optional (settings ? "*") "*";
  configText =
    lib.concatStringsSep "\n\n" (map (name: renderBlock name settings.${name}) orderedBlocks) + "\n";
in
lib.optionalAttrs (toggles.ssh.enable or false) {
  # HM `programs.ssh.package` defaults to null and the old module never set
  # it, so HM installed no openssh package (`home.packages = optional
  # (cfg.package != null) cfg.package`); system openssh comes from NixOS.
  packages = [ ];
  files.".ssh/config" = {
    source = pkgs.writeText "ssh-config" configText;
    # Written as a regular 0600 copy by homeEnv (mode="copy"), replacing
    # the old home.activation symlink->600 hack; dirPermissions chmods the
    # parent dir (~/.ssh) to 0700 as the old activation script did.
    mode = "copy";
    permissions = "0600";
    dirPermissions = "0700";
  };
  sessionVariables = { };
  systemdUserServices = { };
  dconf = { };
}
