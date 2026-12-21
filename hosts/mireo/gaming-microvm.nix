# On-demand gaming VM (microVM on br0) with the host GTX 1070 passed
# through via VFIO. The GPU is time-shared with host Ollama (see gpu.nix):
# only one consumer can hold it, `gpu-switch gaming|ollama` on the host
# swaps the driver binding and starts the matching unit. The VM never
# autostarts. Streaming via Sunshine in the guest (Moonlight client).
{ lib, pkgs, ... }:
let
  # Epic Games Launcher wrapper, adapted from
  # https://github.com/bl4dee/fortnite-linux-fps-guide (examples/fortnite-launcher.nix):
  # steam-run with host /tmp (EAC installer), VKD3D Xid-109 workaround,
  # APPIMAGE self-update loop, Intel-hybrid taskset pinning (no-op here:
  # no cpu_core sysfs in the microVM). Adaptations for this guest:
  # AppImage + appimage-run cache live on the persistent /srv/games volume
  # (guest home is ephemeral), NOT in ~/Downloads / ~/.cache.
  # Deliberately NOT imported from upstream: lanzaboote + nixos-eac
  # (needs bare-metal UEFI/systemd-boot + CachyOS-signed kernel — a
  # microvm.nix guest direct-boots with no EFI/TPM/lockdown; see wiki
  # dienste/gaming) and hardware.nvidia.open (Pascal GTX 1070 needs the
  # closed legacy_580 below).
  epicDir = "/srv/games/epic";
  steamRun = (pkgs.steam.override { privateTmp = false; }).run;
  # stdenv.cc.cc.lib: steam-run's FHS rootfs ships no libstdc++.so.6, so
  # the launcher dies at exec without it (verified live 2026-12-21).
  epicExtraLibs = lib.makeLibraryPath (
    with pkgs;
    [
      libgpg-error
      libgcrypt
      e2fsprogs
      gmp
      stdenv.cc.cc.lib
    ]
  );
  epicGames = pkgs.writeShellApplication {
    name = "epic-games";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      util-linux
      appimage-run
      libnotify
    ];
    text = ''
      newest() {
        { find "${epicDir}" -maxdepth 1 -name 'EpicGamesLauncher*.AppImage' -printf '%T@ %p\n' 2>/dev/null
          find "$HOME/Downloads" -maxdepth 1 -name 'EpicGamesLauncher*.AppImage' -printf '%T@ %p\n' 2>/dev/null
        } | sort -rn | head -n1 | cut -d' ' -f2- || true
      }
      img=$(newest)
      if [ -z "$img" ]; then
        notify-send "Epic Games" "No EpicGamesLauncher*.AppImage in ${epicDir}" || true
        echo "Download the Linux launcher from https://launcher.epicgames.com into ${epicDir}" >&2
        exit 1
      fi
      export VKD3D_DISABLE_EXTENSIONS="VK_NV_raw_access_chains''${VKD3D_DISABLE_EXTENSIONS:+,$VKD3D_DISABLE_EXTENSIONS}"
      # /usr/lib64: inside steam-run's FHS that dir holds libX11 etc., but
      # the FHS ld.so.cache doesn't index it — without this the launcher
      # dies with "libX11.so.6: cannot open shared object" (verified live).
      export LD_LIBRARY_PATH="${epicExtraLibs}:/usr/lib64''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      pin=()
      if [ -r /sys/devices/cpu_core/cpus ]; then
        pin=(taskset -c "$(cat /sys/devices/cpu_core/cpus)")
      fi
      cache="${epicDir}/appimage-run"
      mkdir -p "$cache"
      while true; do
        sum=$(sha256sum "$img" | cut -d' ' -f1)
        r="$cache/$sum"
        [ -x "$r/AppRun" ] || appimage-run -x "$r" "$img" >/dev/null
        for d in "$cache"/*/; do
          d=''${d%/}
          [ "$d" != "$r" ] && [ -e "$d/usr/bin/EpicGamesLauncher" ] && rm -rf "$d"
        done
        status=0
        APPIMAGE="$img" "''${pin[@]}" ${steamRun}/bin/steam-run "$r/AppRun" "$@" || status=$?
        img=$(newest)
        [ -n "$img" ] && [ "$(sha256sum "$img" | cut -d' ' -f1)" != "$sum" ] || exit "$status"
        echo "Epic Games Launcher updated, restarting" >&2
      done
    '';
  };
  epicDesktop = pkgs.makeDesktopItem {
    name = "epic-games";
    desktopName = "Epic Games Launcher";
    exec = "epic-games %U";
    icon = "applications-games";
    categories = [ "Game" ];
    mimeTypes = [ "x-scheme-handler/com.epicgames.launcher" ];
  };
in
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
        # Fortnite FPS guide (adapted, see epicGames above): 10 GiB shader
        # caches persisted on /srv/games (guest home is ephemeral, so cache
        # paths are redirected off ~/.cache). The guide's performance
        # power profile is dropped: the guest has no cpufreq governor
        # sysfs and its power-profiles-daemon only offers
        # power-saver/balanced (verified live 2026-12-21: `set performance`
        # exits 2) — vCPUs are host-scheduled, host governor untouched.
        environment.variables = {
          __GL_SHADER_DISK_CACHE_SIZE = "10737418240"; # 10 GiB, NVIDIA
          __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
          __GL_SHADER_DISK_CACHE_PATH = "${epicDir}/shader-cache";
          MESA_SHADER_CACHE_MAX_SIZE = "10G"; # AMD/Intel (unused on Pascal, harmless)
          MESA_SHADER_CACHE_DIR = "${epicDir}/mesa-cache";
        };
        systemd.tmpfiles.rules = [
          "d ${epicDir} 0750 lucy users - -"
          "d ${epicDir}/appimage-run 0750 lucy users - -"
          "d ${epicDir}/shader-cache 0750 lucy users - -"
          "d ${epicDir}/mesa-cache 0750 lucy users - -"
          # Launcher state (verified live: ~/.local/share|cache/com.epicgames.eglv2)
          # persisted on the volume; home is ephemeral. Install/games path
          # must additionally be chosen as /srv/games in the launcher.
          "d ${epicDir}/share-com.epicgames.eglv2 0750 lucy users - -"
          "d ${epicDir}/cache-com.epicgames.eglv2 0750 lucy users - -"
          # Parent dirs must be lucy-owned tmpfiles entries too, or
          # tmpfiles refuses the L below (root-owned .local transition,
          # verified live) and the launcher cannot write its state.
          "d /home/lucy/.local 0750 lucy users - -"
          "d /home/lucy/.local/share 0750 lucy users - -"
          "d /home/lucy/.cache 0750 lucy users - -"
          "L /home/lucy/.local/share/com.epicgames.eglv2 - - - - ${epicDir}/share-com.epicgames.eglv2"
          "L /home/lucy/.cache/com.epicgames.eglv2 - - - - ${epicDir}/cache-com.epicgames.eglv2"
        ];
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
          epicGames
          epicDesktop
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
