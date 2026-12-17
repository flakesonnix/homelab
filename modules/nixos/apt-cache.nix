{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.aptCache;
  user = "aptcacher";
  logDir = "/var/log/apt-cacher-ng";
  # Upstream ships CacheDir=/var/tmp; strip the values we override instead of
  # appending duplicates (apt-cacher-ng parses the first occurrence).
  configFile = pkgs.runCommand "acng.conf" { } ''
        grep -Ev '^[[:space:]]*(CacheDir|LogDir|Port|BindAddress):' \
          ${pkgs.apt-cacher-ng}/etc/apt-cacher-ng/acng.conf > "$out"
        cat >> "$out" <<EOF
    CacheDir: ${cfg.dataDir}
    LogDir: ${logDir}
    Port: ${toString cfg.port}
    BindAddress: ${cfg.listen}
    EOF
  '';
in
{
  config = lib.mkIf cfg.enable {
    users.users.${user} = {
      isSystemUser = true;
      group = user;
      home = cfg.dataDir;
      createHome = false;
      description = "apt-cacher-ng service user";
    };
    users.groups.${user} = { };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 ${user} ${user} - -"
      "d ${logDir} 0750 ${user} ${user} - -"
    ];

    environment.etc."apt-cacher-ng/acng.conf".source = configFile;

    # br0 is trusted already; keep the proxy port explicit so it is obvious
    # that no WAN interface is allowed.
    networking.firewall.interfaces.br0.allowedTCPPorts = [ cfg.port ];

    systemd.services.apt-cacher-ng = {
      description = "apt-cacher-ng (LAN HTTP apt proxy)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.apt-cacher-ng}/bin/apt-cacher-ng -c /etc/apt-cacher-ng ForeGround=1";
        User = user;
        Group = user;
        Restart = "on-failure";
        NoNewPrivileges = true;
      };
    };
  };
}
