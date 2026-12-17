# Immich: private HTTPS entry point, native login for web/mobile clients.
# All state lives on a local guest volume, independent of the offline /data disk.
{ pkgs, ... }:
let
  certs = import ../../lib/certs.nix;
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "media";
      ip = (import ./vm-ips.nix).immich;
      mem = 3072; # measured ~1.1G used of 4096, 2.8G avail (2026-12-14)
      vcpu = 4;
      tcpPorts = [
        22
        2283
      ];
      volumes = [
        {
          # New image: retain any old 8-GiB placeholder disk untouched.
          image = "immich-local-data.img";
          mountPoint = "/data/immich";
          size = 65536;
        }
      ];
      config = {
        imports = [
          ../../modules/nixos/immich.nix
          # Reuse the host-only backend firewall, not the LDAP browser gateway.
          (import ./ldap-web-guard.nix [ 2283 ])
        ];
        lucy.services.immich = {
          enable = true;
          dataDir = "/data/immich";
        };
        time.timeZone = "Europe/Berlin";
      };
    })
  ];

  services.caddy.virtualHosts = {
    "http://immich.home.arpa".extraConfig = "redir https://immich.home.arpa{uri} 308";
    "https://immich.home.arpa".extraConfig = ''
      tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
      @lan remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64
      handle @lan {
        reverse_proxy ${(import ./vm-ips.nix).immich}:2283
      }
      handle {
        respond 403
      }
    '';
  };

  services.uptime-kuma-sync.monitors.immich = {
    type = "http";
    target = "https://immich.home.arpa/api/server/ping";
    group = "Apps";
    tags.role = "photos";
  };

  # The shared base requires a stable, host-provisioned key directory.
  systemd.services.media-host-keys = {
    description = "Provision stable SSH host keys for Immich";
    requiredBy = [ "microvm-virtiofsd@media.service" ];
    before = [ "microvm-virtiofsd@media.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/media/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
