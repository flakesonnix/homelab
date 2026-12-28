{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.torRelay;
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.dirPort == null || cfg.orPort != cfg.dirPort;
        message = "lucy.services.torRelay: orPort and dirPort must differ";
      }
    ];
    # Middle relay only (role = "relay", ExitPolicy forced reject by the
    # nixpkgs module for non-exit roles): no exit traffic originates from
    # mireo's WAN IP and no abuse complaints land with the residential ISP.
    # Tor binds loopback only; the public side is the SSH reverse tunnel
    # below (same gelbetasse pattern as mumble-gelbetasse-forward), so no
    # firewall port opens on mireo at all. Outbound relay/directory
    # connections still leave via the WAN directly.
    services.tor = {
      enable = true;
      openFirewall = false;
      client.enable = false;
      relay = {
        enable = true;
        role = "relay";
      };
      settings = lib.mkMerge [
        {
          Nickname = cfg.nickname;
          ContactInfo = cfg.contactInfo;
          # Advertised in the descriptor; without it Tor would publish
          # mireo's NAT/WAN address (192.168.178.25), which is unreachable.
          Address = cfg.publicAddress;
          ORPort = [
            {
              addr = "127.0.0.1";
              port = cfg.orPort;
            }
          ];
          BandwidthRate = cfg.bandwidthRate;
          BandwidthBurst = cfg.bandwidthBurst;
        }
        (lib.optionalAttrs (cfg.dirPort != null) {
          DirPort = [
            {
              addr = "127.0.0.1";
              port = cfg.dirPort;
            }
          ];
          DirCache = true;
        })
      ];
    };

    # Public inbound path: gelbetasse:<orPort> -> 127.0.0.1:<orPort> on
    # mireo (and the same for dirPort). VPS prerequisites (outside this
    # repo, already in place for Minecraft/Mumble/XMPP): GatewayPorts
    # clientspecified in sshd, lucy's key in root@gelbetasse
    # authorized_keys + host key in ~lucy/.ssh/known_hosts, and the
    # provider firewall must allow TCP orPort/dirPort on the VPS.
    systemd.services.tor-gelbetasse-forward = lib.mkIf (cfg.forwardHost != null) {
      description = "Forward public Tor relay ports from gelbetasse to local Tor";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "tor.service"
      ];
      wants = [
        "network-online.target"
        "tor.service"
      ];
      serviceConfig = {
        Type = "simple";
        User = "lucy";
        ExecStart = "${pkgs.openssh}/bin/ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':${toString cfg.orPort}:127.0.0.1:${toString cfg.orPort}'${
          lib.optionalString (
            cfg.dirPort != null
          ) " -R ':${toString cfg.dirPort}:127.0.0.1:${toString cfg.dirPort}'"
        } root@${cfg.forwardHost}";
        Restart = "always";
        RestartSec = "10s";
      };
    };
  };
}
