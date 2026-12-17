# On-demand gaming VM (microVM on br0) with the host GTX 1070 passed
# through via VFIO. The GPU is time-shared with host Ollama (see gpu.nix):
# only one consumer can hold it, `gpu-switch gaming|ollama` on the host
# swaps the driver binding and starts the matching unit. The VM never
# autostarts. Streaming via Sunshine in the guest (Moonlight client).
{ lib, pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "gaming";
      ip = (import ./vm-ips.nix).gaming;
      mem = 8192;
      vcpu = 4;
      # Sunshine (Moonlight): web UI/HTTPS/RTSP + video/control/audio/mouse.
      # 47990 (base+1) is the current Web UI/PIN-pairing port; upstream's
      # set is TCP -5,0,+1,+21 and UDP +9,+10,+11,+13,+21 around 47989.
      tcpPorts = [
        22
        47984
        47989
        47990
        48010
      ];
      udpPorts = [
        47998
        47999
        48000
        48002
        48010
      ];
      volumes = [
        {
          image = "gaming-data.img";
          mountPoint = "/srv/games";
          size = 65536;
          user = "lucy";
          group = "users";
        }
        {
          # Sunshine credentials/state must survive guest reboots: the
          # microVM rootfs is ephemeral, so without this volume every
          # restart resets the WebUI password, Moonlight pairing and
          # the TLS certificate (verified live 2026-12-17).
          image = "sunshine-data.img";
          mountPoint = "/home/lucy/.config/sunshine";
          size = 256;
          user = "lucy";
          group = "users";
        }
      ];
      config = {
        # Pascal needs the proprietary driver for NVENC encode in Sunshine
        # (nouveau cannot encode); legacy_580 is the last branch for GP104.
        hardware.graphics.enable = true;
        hardware.nvidia = {
          modesetting.enable = true;
          open = false;
          package = pkgs.linuxPackages.nvidiaPackages.legacy_580;
        };
        # Headless Xorg on the passed-through GPU: force a connected
        # display so the driver creates a framebuffer for capture without
        # a physical monitor or EDID dongle.
        services.xserver = {
          enable = true;
          videoDrivers = [ "nvidia" ];
          deviceSection = ''
            Option "ConnectedMonitor" "DFP-0"
          '';
          monitorSection = ''
            HorizSync 28.0 - 83.0
            VertRefresh 56.0 - 76.0
          '';
          screenSection = ''
            DefaultDepth 24
            SubSection "Display"
              Depth 24
              Modes "1920x1080"
            EndSubSection
          '';
        };
        # Cinnamon desktop (X11) instead of Openbox. LightDM autologin
        # from the shared base stays; the forced-mode DFP-0 framebuffer
        # above gives Cinnamon a 1920x1080 display headless and
        # Sunshine captures this X11 session.
        services.xserver.desktopManager.cinnamon.enable = true;
        services.displayManager = {
          defaultSession = "cinnamon";
          autoLogin = {
            enable = true;
            user = "lucy";
          };
        };
        services.sunshine = {
          enable = true;
          autoStart = true;
          # X11 capture needs no capabilities. The setcap wrapper
          # (/run/wrappers/bin/sunshine) runs glibc "secure mode", which
          # ignores LD_LIBRARY_PATH — FFmpeg then cannot dlopen
          # libcuda.so.1 and NVENC is unavailable (verified live in the
          # guest 2026-12-17). Unwrapped binary + explicit driver path:
          capSysAdmin = false;
        };
        systemd.user.services.sunshine.environment.LD_LIBRARY_PATH = "/run/opengl-driver/lib";
        # Headless-microVM Sunshine state fixes (systemd.services below,
        # runs as root before the user manager):
        # - the state volume's root directory is root-owned after mount
        #   (tmpfiles runs before the volume mount), so chown it to lucy
        #   or Sunshine cannot create credentials/ or its config;
        # - system_tray=off: the Qt system tray aborts Sunshine in
        #   microVM guests (every Qt platform plugin fails to map from
        #   the virtiofs ro-store, "failed to map to memory");
        # - csrf_allowed_origins: Sunshine's CSRF protection blocks the
        #   Web-UI credential POST when accessed by IP/hostname origin
        #   (verified live: "CSRF protection blocked request from
        #   origin: https://10.8.0.38:47990" on password setup).
        systemd.services.sunshine-conf = {
          description = "Sunshine state volume + config for headless microVM (tray off, CSRF origins)";
          wantedBy = [ "multi-user.target" ];
          before = [ "user@1000.service" ];
          unitConfig.RequiresMountsFor = "/home/lucy/.config/sunshine";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.writeShellScript "sunshine-conf" ''
              set -eu
              state=/home/lucy/.config/sunshine
              # Fresh ephemeral home: /home/lucy/.config is root-owned at
              # boot, which silently breaks the Cinnamon session (session
              # save + dconf writes fail, window manager never starts).
              chown lucy:users /home/lucy/.config "$state"
              install -d -o lucy -g users "$state/credentials"
              conf="$state/sunshine.conf"
              touch "$conf"
              grep -q '^system_tray' "$conf" || echo 'system_tray = off' >>"$conf"
              grep -q '^csrf_allowed_origins' "$conf" || \
                echo 'csrf_allowed_origins = https://10.8.0.38:47990,https://gaming.home.arpa:47990' >>"$conf"
              chown lucy:users "$conf"
            ''}";
          };
        };
        programs.steam.enable = true;
        programs.gamemode.enable = true;
        programs.fish.enable = true;
        # CLI tools (mirrors the p53 selection) + gaming launchers.
        # Binaries live in the read-only store; configs under ~ are
        # ephemeral unless on a volume (see sunshine-data above).
        environment.systemPackages = with pkgs; [
          git
          helix
          emacs-pgtk
          neovim
          fzf
          bat
          eza
          ripgrep
          fd
          jq
          wget
          curl
          htop
          btop
          fastfetch
          tmux
          gh
          python3
          alacritty
          heroic
          lutris
          protonup-qt
          mangohud
          gamescope
          vesktop
        ];
        users.users.lucy = {
          isNormalUser = true;
          shell = pkgs.fish;
          extraGroups = [
            "wheel"
            "video"
            "input"
            "audio"
          ];
        };
        boot.kernelModules = [ "snd_hda_intel" ];
        # Passed-through GTX 1070 (01:00.0) + its HDMI audio (01:00.1).
        # Binding to vfio-pci is managed by gpu-switch on the host.
        microvm.qemu.extraArgs = [
          "-device"
          "vfio-pci,host=01:00.0,id=gpu0"
          "-device"
          "vfio-pci,host=01:00.1,id=gpu0audio"
        ];
      };
    })
  ];

  # The GPU is shared with host Ollama (gpu.nix); autostart would fight
  # the nvidia binding. gpu-switch starts this unit on demand.
  microvm.vms.gaming.autostart = lib.mkForce false;

  # Stable SSH host keys, provisioned on the host like musicbox/wiki.
  systemd.services.gaming-host-keys = {
    description = "Provision stable SSH host keys for gaming";
    requiredBy = [ "microvm-virtiofsd@gaming.service" ];
    before = [ "microvm-virtiofsd@gaming.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/gaming/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
