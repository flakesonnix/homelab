# Minecraft Java + Geyser server (systemd wrapper around a manually
# maintained server directory, e.g. /home/lucy/mcserver with Paper's
# server.jar, world, plugins).
#
# Only the SERVICE is declarative: world, configs, plugins and the jar
# itself stay manual files (nothing is overwritten). The unit runs as
# cfg.user (default lucy) with WorkingDirectory=cfg.dataDir, so relative
# paths, plugin data and EULA handling behave exactly like a manual
# `java -jar server.jar nogui` start.
#
# Console: there is none attached (StandardInput null). Logs via
# `journalctl -u minecraft -f` plus the server's own logs/ dir. In-game
# admin works via ops.json; start/stop/restart via systemctl — user
# cfg.user may manage the unit without root (polkit rule below).
#
# With cfg.idleStop the server stops after idleStopMinutes without
# players and wakes on the next join (see minecraft-idle-watch/-proxy
# below; scripts/minecraft-idle.py). Needs RCON in the manual
# server.properties (rcon.enabled=true, non-empty rcon.password) — the
# watcher stays inactive until then. Bedrock/Geyser (UDP 19132) cannot
# wake a stopped server; a Java join or manual start is needed first.
# Geyser/Floodgate run as plugins in the same JVM (same ports as manual).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.minecraft;
  # Wake proxy + idle watcher (scripts/minecraft-idle.py). Global options
  # must precede the subcommand (argparse).
  idleScript = "${pkgs.python3}/bin/python3 ${../../scripts/minecraft-idle.py} --systemctl ${config.systemd.package}/bin/systemctl --nft ${lib.getExe' pkgs.nftables "nft"}";
  # With idle-stop the public tunnel lands on the proxy port; the proxy
  # forwards to the real server once it is awake.
  forwardPort = if cfg.idleStop then "25567" else "25565";
in
{
  options.lucy.services.minecraft = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    user = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "lucy";
    };
    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/home/lucy/mcserver";
    };
    jar = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "server.jar";
    };
    memory = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "6G";
    };
    # Open the Java port (and Geyser's Bedrock port) on tailscale0.
    tailscale = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    # Public SSH reverse tunnel target: <user>@<host>:25565 on the
    # remote side is forwarded to the local Minecraft port. null
    # disables the tunnel.
    tailscaleForwardHost = lib.mkOption {
      type = lib.types.nullOr lib.types.nonEmptyStr;
      default = null;
    };
    tailscaleForwardUser = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "root";
    };
    # Stop the server when no players are online (frees all RAM/CPU)
    # and wake it on the next join via the idle proxy. Requires
    # RCON enabled in server.properties (rcon.enabled=true and a
    # non-empty rcon.password); without it the watcher stays inactive.
    idleStop = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    idleStopMinutes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
    };
    javaPackage = lib.mkOption {
      type = lib.types.package;
      # Paper 26.x needs Java 25 (class file 69.0); Temurin 21 dies
      # with UnsupportedClassVersionError (seen 2026-10-03, exit 1).
      default = pkgs.temurin-jre-bin-25;
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.minecraft = {
      description = "Minecraft Java + Geyser server";
      # With idle-stop the server starts on demand (proxy/manual start),
      # not at boot.
      wantedBy = lib.optionals (!cfg.idleStop) [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        WorkingDirectory = cfg.dataDir;
        ExecStart = "${cfg.javaPackage}/bin/java -Xms${cfg.memory} -Xmx${cfg.memory} -XX:+UseG1GC -XX:+ParallelRefProcEnabled -XX:MaxGCPauseMillis=200 -XX:+UnlockExperimentalVMOptions -XX:+DisableExplicitGC -XX:+AlwaysPreTouch -XX:G1NewSizePercent=30 -XX:G1MaxNewSizePercent=40 -XX:G1HeapRegionSize=8M -XX:G1ReservePercent=20 -XX:G1HeapWastePercent=5 -XX:G1MixedGCCountTarget=4 -XX:InitiatingHeapOccupancyPercent=15 -XX:G1MixedGCLiveThresholdPercent=90 -XX:G1RSetUpdatingPauseTimePercent=5 -XX:SurvivorRatio=32 -XX:+PerfDisableSharedMem -XX:MaxTenuringThreshold=1 -Dusing.aikars.flags=https://mcflags.emc.gs -Daikars.new.flags=true -jar ${cfg.jar} nogui";
        Restart = "on-failure";
        RestartSec = "30s";
        # World save on /stop can take a while; SIGTERM triggers Paper's
        # clean shutdown, exit code 0 means "left alone" (no restart).
        TimeoutStopSec = "120s";
      };
    };

    # Tailnet access: Paper listens on all interfaces by default, so only
    # the firewall needs opening. This merges with other tailscale0 ports
    # (e.g. Akkoma's 4000) instead of replacing them.
    networking.firewall.interfaces."tailscale0" = lib.mkIf cfg.tailscale {
      allowedTCPPorts = [ 25565 ];
      # Geyser runs as a plugin in the same JVM and listens for Bedrock
      # clients on UDP 19132.
      allowedUDPPorts = [ 19132 ];
    };

    # Public endpoint: SSH reverse tunnel from mireo to the remote host.
    # The remote sshd needs `GatewayPorts clientspecified` so 0.0.0.0 binds
    # are accepted; cfg.user's SSH key must be in the remote authorized_keys
    # and the host key in ~cfg.user/.ssh/known_hosts. Nothing here touches
    # the tailnet interface: traffic arrives at the VPS and is tunnelled
    # directly to Minecraft's loopback port on this machine.
    systemd.services."minecraft-tailscale-forward" = lib.mkIf (cfg.tailscaleForwardHost != null) {
      description = "Forward ${cfg.tailscaleForwardHost}:25565 to local Minecraft";
      wantedBy = [ "multi-user.target" ];
      # With idle-stop the tunnel must not pull the server up at boot:
      # it targets the proxy, which wakes the server on first connection.
      after = [ "network-online.target" ] ++ lib.optionals (!cfg.idleStop) [ "minecraft.service" ];
      wants = [ "network-online.target" ] ++ lib.optionals (!cfg.idleStop) [ "minecraft.service" ];
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        # Empty bind address = wildcard with GatewayPorts clientspecified.
        # An explicit `0.0.0.0` is treated as loopback by OpenSSH 10 here.
        ExecStart = "${pkgs.openssh}/bin/ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':25565:127.0.0.1:${forwardPort}' ${cfg.tailscaleForwardUser}@${cfg.tailscaleForwardHost}";
        Restart = "always";
        RestartSec = "10s";
      };
    };

    # Idle-stop wake proxy: listens on loopback 25567. When the server is
    # stopped, an nft REDIRECT (installed by the watcher/proxy) sends
    # incoming 25565 traffic here; the proxy starts minecraft.service,
    # waits for it to accept, drops the redirect and splices the bytes.
    # CAP_NET_ADMIN is only for the nft redirect table; start/stop goes
    # through the polkit rule below.
    systemd.services.minecraft-proxy = lib.mkIf cfg.idleStop {
      description = "Minecraft wake-on-connect proxy";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = "${cfg.dataDir}/server.properties";
      serviceConfig = {
        User = cfg.user;
        AmbientCapabilities = [ "CAP_NET_ADMIN" ];
        ExecStart = "${idleScript} proxy --listen 127.0.0.1 --startup-timeout 180";
        Restart = "always";
        RestartSec = "5s";
      };
    };

    # Idle watcher (every minute): RCON player count; after
    # idleStopMinutes with zero players it stops the server and installs
    # the redirect above. Fail-safe: RCON disabled/unreachable = no stop.
    systemd.services.minecraft-idle-watch = lib.mkIf cfg.idleStop {
      description = "Stop Minecraft when no players are online";
      unitConfig.ConditionPathExists = "${cfg.dataDir}/server.properties";
      startAt = "minutely";
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        AmbientCapabilities = [ "CAP_NET_ADMIN" ];
        StateDirectory = "minecraft-idle";
        ExecStart = "${idleScript} watch --properties ${cfg.dataDir}/server.properties --state-file /var/lib/minecraft-idle/empty-since --idle-minutes ${toString cfg.idleStopMinutes}";
        # A clean world save on stop can take a while.
        TimeoutStartSec = "300s";
      };
    };

    # cfg.user manages the unit without root password (start/stop/restart;
    # same pattern as the libvirt rule in data/hosts/mireo/settings.nix).
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            subject.user == "${cfg.user}" &&
            action.lookup("unit") == "minecraft.service") {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
