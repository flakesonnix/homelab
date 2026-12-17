{
  config,
  pkgs,
  ...
}:
let
  server = config.services.atticd;
  serverConfig = (pkgs.formats.toml { }).generate "attic-bootstrap.toml" server.settings;
in
{
  services.atticd.settings = {
    allowed-hosts = [
      "attic.home.arpa"
      "127.0.0.1"
      "localhost"
    ];
    api-endpoint = "https://attic.home.arpa/";
  };

  systemd.services.attic-cache-setup = {
    description = "Provision the homelab Attic cache and a scoped p53 upload token";
    wantedBy = [ "multi-user.target" ];
    requires = [ "atticd.service" ];
    after = [ "atticd.service" ];
    path = [
      pkgs.attic-client
      pkgs.curl
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = server.user;
      Group = server.group;
      EnvironmentFile = server.environmentFile;
      RuntimeDirectory = "attic-cache-setup";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''
      set -eu
      export HOME="$RUNTIME_DIRECTORY"
      export XDG_CONFIG_HOME="$RUNTIME_DIRECTORY"
      curl --fail --silent --show-error --retry 15 --retry-connrefused \
        --retry-delay 1 --max-time 5 http://127.0.0.1/ >/dev/null
      admin_token=$(${server.package}/bin/atticadm -f ${serverConfig} make-token \
        --sub bootstrap --validity '5 minutes' --pull homelab \
        --create-cache homelab --configure-cache homelab \
        --configure-cache-retention homelab)
      attic login bootstrap http://127.0.0.1/ "$admin_token"
      unset admin_token
      if ! attic cache info bootstrap:homelab >/dev/null 2>&1; then
        attic cache create bootstrap:homelab --public
      fi
      # Never regenerate the cache signing key: Nix clients pin its public half.
      attic cache configure bootstrap:homelab --public --priority 41
      ${server.package}/bin/atticadm -f ${serverConfig} make-token \
        --sub p53 --validity '1 year' --pull homelab --push homelab \
        > ${config.lucy.services.attic.dataDir}/p53-token.new
      mv ${config.lucy.services.attic.dataDir}/p53-token.new \
        ${config.lucy.services.attic.dataDir}/p53-token
      attic cache info bootstrap:homelab
    '';
  };
}
