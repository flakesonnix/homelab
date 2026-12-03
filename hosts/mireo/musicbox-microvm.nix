# Lightweight web controller and local ALSA player, independent of /data.
{ pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "musicbox";
      ip = (import ./vm-ips.nix).musicbox;
      mem = 768;
      vcpu = 2;
      tcpPorts = [ 22 ];
      config = {
        imports = [ (import ./musicbox-service.nix { }) ];
        networking.firewall.extraCommands = ''
          iptables -w -A nixos-fw -p tcp -s 10.8.0.1 --dport 8095 -j nixos-fw-accept
          ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::1 --dport 8095 -j nixos-fw-accept
        '';
        microvm.devices = [
          {
            bus = "usb";
            path = "vendorid=0x08bb,productid=0x2902";
          }
        ];
        boot.kernelModules = [ "snd-usb-audio" ];
      };
    })
  ];

  # microvm.nix does not create USB passthrough permissions automatically.
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="08bb", ATTR{idProduct}=="2902", GROUP="kvm", MODE="0660"
  '';

  # A device already plugged in when the udev rule is deployed retains its
  # previous permissions. Reapply the rule and wait before QEMU opens it.
  # If absent, the trigger is a no-op; normal udev rules handle later plugs.
  systemd.services.musicbox-usb-permissions = {
    description = "Apply Behringer USB permissions before starting musicbox";
    before = [ "microvm@musicbox.service" ];
    after = [ "systemd-udevd.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.systemd}/bin/udevadm trigger --action=change --subsystem-match=usb --attr-match=idVendor=08bb --attr-match=idProduct=2902 --settle";
    };
  };
  systemd.services."microvm@musicbox".requires = [ "musicbox-usb-permissions.service" ];

  systemd.services.musicbox-host-keys = {
    description = "Provision stable SSH host keys for musicbox";
    requiredBy = [ "microvm-virtiofsd@musicbox.service" ];
    before = [ "microvm-virtiofsd@musicbox.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/musicbox/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
