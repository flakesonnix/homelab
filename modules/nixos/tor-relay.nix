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
  options.lucy.services.torRelay = lib.mkOption {
    type = lib.types.submodule (_: {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        # Tor nickname (1-19 alphanumeric chars; uniqueness comes from
        # the generated fingerprint, not the name).
        nickname = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "mireo";
        };
        # Published in the relay descriptor. Keep it non-personal (it is
        # public); set a routed abuse@ mailbox once one exists.
        contactInfo = lib.mkOption {
          type = lib.types.nullOr lib.types.nonEmptyStr;
          default = null;
        };
        # Loopback ORPort on this host; the gelbetasse tunnel (below)
        # exposes the same number publicly.
        orPort = lib.mkOption {
          type = lib.types.port;
          default = 9001;
        };
        # Directory port (serves the consensus as a directory cache).
        # null disables it (and its tunnel leg).
        dirPort = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = 9030;
        };
        # Address advertised in the descriptor (Address in torrc):
        # must resolve to the public entry point, not to this host's
        # NAT address.
        publicAddress = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "gelbetasse.org";
        };
        # Tor bandwidth units ("5 MB", "10 MB", ...). Caps the relay so
        # it cannot saturate the shared uplink/VPS tunnel.
        bandwidthRate = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "5 MB";
        };
        bandwidthBurst = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "10 MB";
        };
        # SSH reverse-tunnel target (root@<host>); null = no tunnel
        # (directly reachable host, e.g. a public-IP server).
        forwardHost = lib.mkOption {
          type = lib.types.nullOr lib.types.nonEmptyStr;
          default = "gelbetasse.org";
        };
      };
    });
  };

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
