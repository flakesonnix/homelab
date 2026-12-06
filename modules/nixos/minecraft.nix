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
# Geyser/Floodgate run as plugins in the same JVM (same ports as manual).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.minecraft;
in
{
  config = lib.mkIf cfg.enable {
    systemd.services.minecraft = {
      description = "Minecraft Java + Geyser server";
      wantedBy = [ "multi-user.target" ];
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
      after = [
        "network-online.target"
        "minecraft.service"
      ];
      wants = [
        "network-online.target"
        "minecraft.service"
      ];
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        # Empty bind address = wildcard with GatewayPorts clientspecified.
        # An explicit `0.0.0.0` is treated as loopback by OpenSSH 10 here.
        ExecStart = "${pkgs.openssh}/bin/ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':25565:127.0.0.1:25565' ${cfg.tailscaleForwardUser}@${cfg.tailscaleForwardHost}";
        Restart = "always";
        RestartSec = "10s";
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
