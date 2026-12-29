{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.iventoy;
  # iVentoy refuses to start when its own binary checksum does not match
  # ("Linux x86_64 checksum not match"), so the shipped ELF must stay
  # byte-identical: no autoPatchelf. It runs through the nix-ld drop-in
  # loader instead (programs.nix-ld below); its bundled libraries are
  # found via the upstream RPATH ./lib/lin64 relative to the state dir.
  # The wrapper resolves its own directory with readlink -f, so a real
  # copy of iventoy.sh (not a symlink) anchors the runtime tree here:
  # lib/doc/driver/repo are symlinks into the store, data/ holds the
  # WebUI-saved config.dat next to symlinked shipped files, iso/ is a
  # real directory for operator-supplied ISOs (may be a symlink to
  # /data/iso once the mireo data disk is back).
  # Without a saved config.dat the -R auto-run exits immediately,
  # which would fail service activation. Fall back to a WebUI-only
  # start so the first-time browser setup can happen; once the
  # config is saved, later starts use -R.
  startScript = pkgs.writeShellScript "iventoy-start" ''
    set -euo pipefail
    if [ -f "${cfg.dataDir}/data/config.dat" ]; then
      exec ${cfg.dataDir}/iventoy.sh -R start
    fi
    exec ${cfg.dataDir}/iventoy.sh start
  '';
  initScript = pkgs.writeShellScript "iventoy-init" ''
    set -euo pipefail
    dataDir=${cfg.dataDir}
    pkg=${cfg.package}
    mkdir -p "$dataDir/data" "$dataDir/iso" "$dataDir/log/client" \
      "$dataDir/log/history" "$dataDir/user/tftproot"
    ln -sfn "$pkg/lib" "$dataDir/lib"
    ln -sfn "$pkg/doc" "$dataDir/doc"
    ln -sfn "$pkg/driver" "$dataDir/driver"
    ln -sfn "$pkg/repo" "$dataDir/repo"
    ln -sfn "$pkg/version.txt" "$dataDir/version.txt"
    cp -f "$pkg/iventoy.sh" "$dataDir/iventoy.sh"
    chmod +x "$dataDir/iventoy.sh"
    for f in "$pkg"/data/*; do
      ln -sfn "$f" "$dataDir/data/$(basename "$f")"
    done
  '';
in
{
  options.lucy.services.iventoy = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/iventoy { };
    };
    # Runtime tree (wrapper copy, lib symlink, data/, iso/, log/).
    # iso/ holds the boot ISOs; replace it with a symlink to
    # /data/iso once the mireo data disk is back (see iventoy.nix).
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/iventoy";
    };
    # Daily timer fetching/updating the common ISOs into
    # <dataDir>/iso (scripts/iventoy-fetch-isos.sh).
    autoFetchIsos = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
  };

  config = lib.mkIf cfg.enable {
    # System-wide generic-binary loader; required because iVentoy's
    # self-checksum rejects any patched ELF (see above). pcre2/libffi
    # are needed by the bundled libglib in lib/lin64.
    programs.nix-ld = {
      enable = true;
      libraries = [
        pkgs.pcre2
        pkgs.libffi
      ];
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0755 root root - -"
      "d ${cfg.dataDir}/data 0755 root root - -"
      "d ${cfg.dataDir}/log/client 0755 root root - -"
      "d ${cfg.dataDir}/log/history 0755 root root - -"
      "d ${cfg.dataDir}/user/tftproot 0755 root root - -"
    ];

    # br0 is trusted already; keep the PXE ports explicit so it is
    # obvious that no WAN interface is allowed. ProxyNet mode (set
    # in the WebUI, persisted in data/config.dat): dnsmasq stays
    # the DHCP authority; iVentoy snoops UDP 67 and answers on
    # 4011 with next-server/bootfile only (iPXE clients never send
    # a discover to 4011), plus TFTP 69 and boot files on TCP 16000.
    # The WebUI (26000) is deliberately NOT opened on br0: it is
    # only reachable via loopback through Caddy's SSO-gated
    # https://iventoy.home.arpa (see sso-web.nix gateway). br0 is
    # a trusted interface, so the allowlist alone cannot enforce
    # this — drop the port explicitly before the firewall chain.
    networking.nftables.tables."iventoy-webui" = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority -10; policy accept;
          iifname "br0" tcp dport 26000 drop
        }
      '';
    };
    networking.firewall.interfaces.br0 = {
      allowedTCPPorts = [
        16000
      ];
      allowedUDPPorts = [
        67
        69
        4011
      ];
    };

    systemd.services.iventoy-fetch-isos = lib.mkIf cfg.autoFetchIsos {
      description = "iVentoy: fetch/update common boot ISOs";
      # Service PATH does not include the login profile; the script
      # needs curl/jq + coreutils explicitly.
      environment.PATH = lib.mkForce (
        lib.makeBinPath [
          pkgs.curl
          pkgs.jq
          pkgs.coreutils
          pkgs.gawk
          pkgs.findutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.util-linux
          pkgs.unzip
        ]
      );
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${../../scripts/iventoy-fetch-isos.sh} ${cfg.dataDir}/iso";
        Nice = 10;
        IOSchedulingClass = "idle";
        TimeoutStartSec = "6h";
      };
    };

    systemd.timers.iventoy-fetch-isos = lib.mkIf cfg.autoFetchIsos {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "1h";
        # Not Persistent: a catch-up run must not join the switch
        # transaction (multi-GB downloads would stall activation).
        Persistent = false;
      };
    };

    systemd.services.iventoy = {
      description = "iVentoy PXE boot server (ProxyDHCP mode)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "sys-devices-virtual-net-br0.device"
      ];
      wants = [ "network-online.target" ];
      bindsTo = [ "sys-devices-virtual-net-br0.device" ];
      serviceConfig = {
        Type = "forking";
        PIDFile = "/var/run/iventoy.pid";
        Environment = [
          "IVENTOY_API_ALL=1"
          "IVENTOY_AUTO_RUN=1"
          "NIX_LD=${pkgs.stdenv.cc.libc}/lib/ld-linux-x86-64.so.2"
          "NIX_LD_LIBRARY_PATH=${cfg.dataDir}/lib/lin64:${
            lib.concatStringsSep ":" (
              map (p: "${lib.getLib p}/lib") [
                pkgs.stdenv.cc.libc
                pkgs.pcre2
                pkgs.libffi
                pkgs.zlib
              ]
            )
          }"
        ];
        ExecStartPre = [ "${initScript}" ];
        ExecStart = "${startScript}";
        ExecStop = "${cfg.dataDir}/iventoy.sh stop";
        WorkingDirectory = cfg.dataDir;
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };
  };
}
