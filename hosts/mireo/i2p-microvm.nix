# LAN I2P gateway and an isolated public eepsite, without host WAN forwards.
{ pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "i2p";
      ip = (import ./vm-ips.nix).i2p;
      mem = 384; # measured ~160M used of 512 (2026-12-14)
      vcpu = 1;
      tcpPorts = [
        22
        17442
      ];
      udpPorts = [ 17442 ];
      volumes = [
        {
          image = "i2p-data.img";
          mountPoint = "/var/lib/i2pd";
          size = 1024;
          user = "i2pd";
          group = "i2pd";
        }
      ];
      config.imports = [ ./i2p-service.nix ];
    })
  ];

  # The shared base expects host-provisioned SSH keys. Create only this new
  # guest's keys, idempotently and before virtiofsd opens its source directory.
  systemd.services.i2p-host-keys = {
    description = "Provision stable SSH host keys for the I2P guest";
    requiredBy = [ "microvm-virtiofsd@i2p.service" ];
    before = [ "microvm-virtiofsd@i2p.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/i2p/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
