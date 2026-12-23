# Lightweight web controller and local ALSA player, independent of /data.
{ pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "musicbox";
      ip = (import ./vm-ips.nix).musicbox;
      mem = 1536; # 512 OOM-killed deno (yt-dlp JS runtime, ~250MB RSS) during mpv ytdl_hook bursts on 2026-12-23 — YouTube playback failed outright; host has ample free RAM
      vcpu = 2;
      tcpPorts = [ 22 ];
      # The guest root is ephemeral, so the web controller's queue state
      # (/var/lib/musicbox/queue.json) needs its own volume to survive a
      # guest/host reboot and resume the unfinished queue.
      volumes = [
        {
          image = "musicbox-data.img";
          mountPoint = "/var/lib/musicbox";
          size = 256;
          user = "musicbox";
          group = "musicbox";
        }
      ];
      config = {
        imports = [ (import ./musicbox-service.nix { }) ];
        networking.firewall.extraCommands = ''
          iptables -w -A nixos-fw -p tcp -s 10.8.0.1 --dport 8095 -j nixos-fw-accept
          ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::1 --dport 8095 -j nixos-fw-accept
        '';
        # Declaring microvm.devices enables the built-in sysbus xHCI as well
        # as a PCI controller. The PCM2902 lands on sysbus, which died when
        # stopping playback ("active urbs" / "HC died"). Define a named PCI
        # controller before the USB device; leaving devices empty keeps the
        # built-in PNP0D10 USB path disabled.
        microvm.qemu = {
          package = pkgs.qemu_kvm.overrideAttrs (old: {
            configureFlags = old.configureFlags ++ [ "--enable-libusb" ];
            buildInputs = old.buildInputs ++ [ pkgs.libusb1 ];
          });
          extraArgs = [
            "-device"
            "qemu-xhci,id=musicbox-usb"
            "-device"
            "usb-host,bus=musicbox-usb.0,vendorid=0x08bb,productid=0x2902"
          ];
        };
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
