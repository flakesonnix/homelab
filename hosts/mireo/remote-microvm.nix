# Remote microVM: RustDesk
# Remote desktop server.
{ pkgs, ... }:
let
  vmIp = (import ./vm-ips.nix).rustdesk;
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "remote";
      ip = vmIp;
      mem = 256; # RAM audit 3 (2026-12-16): guest used 98M, avail 231M of 330M
      vcpu = 1;
      tcpPorts = [
        22
        21115
        21116
        21117
        21118
        21119
      ];
      udpPorts = [ 21116 ];
      volumes = [
        {
          image = "rustdesk-data.img";
          mountPoint = "/data/rustdesk";
          size = 512;
          user = "rustdesk";
          group = "rustdesk";
        }
      ];
      config = {
        imports = [ (import ../../modules/nixos/rustdesk.nix) ];
        lucy.services.rustdesk = {
          enable = true;
          dataDir = "/data/rustdesk";
        };
        services.rustdesk-server = {
          signal = {
            relayHosts = [ "gelbetasse.org:21117" ];
            extraArgs = [
              "-k"
              "_"
            ];
          };
          relay.extraArgs = [
            "-k"
            "_"
          ];
        };
        # SSH forwards TCP, not UDP. Force relay rather than advertising
        # unusable peer-to-peer candidates behind the reverse tunnel.
        systemd.services.rustdesk-signal.environment.ALWAYS_USE_RELAY = "Y";
      };
    })
  ];

  systemd.services.rustdesk-gelbetasse-forward = {
    description = "Forward public RustDesk TCP ports from gelbetasse to the remote VM";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "microvm@remote.service"
    ];
    wants = [
      "network-online.target"
      "microvm@remote.service"
    ];
    serviceConfig = {
      User = "lucy";
      ExecStart = "${pkgs.openssh}/bin/ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':21115:${vmIp}:21115' -R ':21116:${vmIp}:21116' -R ':21117:${vmIp}:21117' -R ':21118:${vmIp}:21118' -R ':21119:${vmIp}:21119' root@gelbetasse.org";
      Restart = "always";
      RestartSec = "10s";
    };
  };
}
