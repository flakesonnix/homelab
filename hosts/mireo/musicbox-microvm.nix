# Music Assistant and a local ALSA player, independent of the offline /data disk.
{ lib, pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "musicbox";
      ip = (import ./vm-ips.nix).musicbox;
      mem = 1536;
      vcpu = 2;
      tcpPorts = [ 22 ];
      volumes = [
        {
          image = "music-assistant-data.img";
          mountPoint = "/var/lib/music-assistant";
          size = 4096;
          user = "music-assistant";
          group = "music-assistant";
        }
      ];
      config = {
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
        # The guest root is ephemeral; pin ownership of the persistent disk.
        users.groups.music-assistant.gid = 2200;
        users.users.music-assistant = {
          isSystemUser = true;
          group = "music-assistant";
          uid = 2200;
        };
        services.music-assistant = {
          enable = true;
          providers = [
            "ytmusic"
            "soundcloud"
            "squeezelite"
            "jellyfin"
          ];
        };
        # A persistent static identity allows the StateDirectory on the VM disk
        # to survive reboots; the upstream DynamicUser default uses /var/lib/private.
        systemd.services.music-assistant.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "music-assistant";
          Group = "music-assistant";
        };
        # The provider binds loopback only; its URL is configured in the UI.
        systemd.services.ytmusic-pot = {
          description = "YouTube Music proof-of-origin token server";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            DynamicUser = true;
            ExecStart = "${lib.getExe pkgs.python314Packages.bgutil-ytdlp-pot-provider} --host 127.0.0.1";
            Restart = "on-failure";
            RestartSec = "5s";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
          };
        };
        services.squeezelite = {
          enable = true;
          name = "Behringer";
          extraArgs = "-s 127.0.0.1 -o plughw:CARD=CODEC,DEV=0";
        };
        systemd.services.squeezelite.serviceConfig = {
          Restart = "always";
          RestartSec = "5s";
        };
      };
    })
  ];

  # microvm.nix does not create USB passthrough permissions automatically.
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTR{idVendor}=="08bb", ATTR{idProduct}=="2902", GROUP="kvm", MODE="0660"
  '';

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
