{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  lucy.base.enable = true;
  # All owner keys: 5× github.com/flakesonnix.keys + p53-local omen key
  # + helianthus deploy key. Same set on every host with SSH.
  lucy.base.sshKey = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOgPFwTysg5vOZ77Zqo9AehacYvO4iTm/T4QTy7MtfD2"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAT5LcBzQCMfPyq0t29vGjz6UCcTXKZWROmUy82A0lrS"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAzrW5cHMre50s8jFSbG6Yzg2TlQkKNQ59qRejIRUM0T"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSg7uG+/7pn6biGGzHTynH7FZUu0YzhfurY0L5GW7Di"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINMermWS2Yxd5lthm6QpCxooP08ppv2+MJxYbHhoBYCz"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOppWJbYYY/Uwy2x4fb5RUUW+VLzLkRODyiha6QRM/tW lucy@omen"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFrxXlvevZfbBd5Ey07hahyXQYrDjk/0I7mrERillcHZ helianthus@nixos"
  ];

  networking.hostName = "p53";
  networking.networkmanager.enable = true;

  # Hydra build agent: connects OUT via gRPC to the devops VM's queue
  # runner (10.8.0.17 = hosts/mireo/vm-ips.nix `woodpecker`) and builds
  # nixbsd-p53 here — cross steps included, hence x86_64-freebsd in
  # systems (the drv `system` of FreeBSD-target derivations; this
  # host's daemon builds them cross). Auth token = sops secret below
  # (same value as mireo's devops/hydra-builder-token). The upstream
  # module creates the hydra-builder user + trusted-users entry; the
  # former manual nologin SSH builder user is gone (runner ignores
  # Nix build-machine files / SSH builders entirely).
  services.hydra-builder = {
    enable = true;
    queueRunnerAddr = "http://10.8.0.17:50051";
    authorizationFile = "/run/secrets/devops/hydra-builder-token";
    settings = {
      systems = [
        "x86_64-linux"
        "x86_64-freebsd"
      ];
      speedFactor = 2;
      maxJobs = 4;
      supportedFeatures = [
        "kvm"
        "big-parallel"
      ];
    };
  };

  # Match the supported Niri shortcuts, but use Super instead of Alt in dwl.
  lucy.dwlScroll.settings =
    lib.recursiveUpdate
      # meowscroll keybinds preset; terminal = null lets the module
      # use the host's themed terminal package.
      (inputs.meowscroll.lib.keybindsFor pkgs null)
      {
        rules = [
          {
            app_id = "ms120bm";
            title = "MS-120BM · Desktop Calculator";
            floating = true;
            borderless = true;
          }
        ];
        discordRpc = {
          enable = true;
          clientId = "1566412441414410262";
          showApp = true;
        };
      };

  # Runtime-only personal image; swaybg exits when dwl closes its Wayland socket.
  lucy.dwlScroll.startupCommands = ''
    ${lib.getExe pkgs.swaybg} --mode fill --image /home/lucy/Pictures/wallpaper.webp &
  '';
  lucy.dwlScroll.visualizer.enable = true;

  # dwl needs the same GPU selection SwayFX used to set up: Intel renders
  # first, NVIDIA also supplies the external display ports. Resolve PCI paths
  # because wlroots uses colons as device-list separators. This runs inside
  # the dwl session, not as a global environment variable.
  lucy.dwlScroll.extraSessionCommands = ''
    unset WLR_DRM_DEVICES
    if [ -e /dev/dri/by-path/pci-0000:00:02.0-card ] && drm_device="$(${pkgs.coreutils}/bin/readlink -f /dev/dri/by-path/pci-0000:00:02.0-card)"; then
      export WLR_DRM_DEVICES="$drm_device"
    fi
    if [ -e /dev/dri/by-path/pci-0000:01:00.0-card ] && drm_device="$(${pkgs.coreutils}/bin/readlink -f /dev/dri/by-path/pci-0000:01:00.0-card)"; then
      export WLR_DRM_DEVICES="''${WLR_DRM_DEVICES:+$WLR_DRM_DEVICES:}$drm_device"
    fi
    unset drm_device
    export NIXOS_OZONE_WL=1
  '';

  # Kein IPv6 auf dem Laptop: alles (NFS, DNS, Druck, VMs, WebUIs) läuft
  # über IPv4 (10.8.0.0/24); v6 brachte nur hängende AAAA-Pfade im Browser.
  # mireo/VMs behalten ihr ULA — stört hier nicht ohne v6-Stack.
  networking.enableIPv6 = false;

  # Time sync: own NTP VM first (single source via vm-ips.nix), public
  # pools as fallback for roaming (timesyncd tries in order). mireo host
  # and microVMs intentionally keep upstream defaults (no guest-boot
  # dependency for the router).
  networking.timeServers = [
    (import ../../../hosts/mireo/vm-ips.nix).ntp
    "0.nixos.pool.ntp.org"
    "1.nixos.pool.ntp.org"
  ];

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    settings.General = {
      Enable = "Source,Sink,Media,Socket";
      Experimental = true;
    };
  };
  services.blueman.enable = true;

  lucy.topology = {
    icon = "devices.laptop";
    hardware.info = "Lenovo ThinkPad P53 · i7-9750H";
  };

  hq.deskflow.enable = false;

  # Lokale VMs auf p53: libvirtd an (TPM vorhanden: /dev/tpmrm0).
  # Alter Workaround (libvirt 12.4 Tss2_Tcti_Device_Init 243/CREDENTIALS bei
  # fehlendem TPM) ist obsolet — fällt der Daemon wieder so, hilft:
  # rm /var/lib/libvirt/secrets/secrets-encryption-key + reboot.
  # Client bleibt zusätzlich für remote mireo:
  # qemu+ssh://root@10.8.0.1/system (programs.virt-manager aus base.nix).
  virtualisation.libvirtd = {
    enable = true;
    qemu.swtpm.enable = true;
  };
  programs.virt-manager.enable = true;

  # Moonlight client for Sunshine streams from the mireo gaming VMs
  # (Linux microVM .38 and Windows VM .40, see hosts/mireo/wiki-pages/
  # dienste/gaming.txt).
  environment.systemPackages = [ pkgs.moonlight-qt ];

  # Podman rootless für lucy; Container können sich per Namen auflösen.
  virtualisation.podman = {
    enable = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  # OBS Studio für Streaming unter Sway: Bild via xdg-desktop-portal-wlr
  # (ScreenCast=wlr, kommt aus programs.sway), Ton via PipeWire
  # (wireplumber läuft, siehe profiles/desktop.nix). Virtuelle Kamera
  # (v4l2loopback) für Videocalls gleich mit an.
  programs.obs-studio = {
    enable = true;
    enableVirtualCamera = true;
    plugins = with pkgs; [
      obs-studio-plugins.obs-pipewire-audio-capture
    ];
  };

  # p53 -> central CUPS queue -> Lexmark over IPP, without Windows/SMB1.
  # A local PPD also lets cupsd start while the laptop is away from the LAN.
  hardware.printers.ensureDefaultPrinter = "Lexmark-MX410";
  hardware.printers.ensurePrinters = [
    {
      name = "Lexmark-MX410";
      location = "mireo";
      deviceUri = "ipp://cups.home.arpa:631/printers/Lexmark-MX410";
      model = "drv:///sample.drv/generic.ppd";
      ppdOptions = {
        PageSize = "A4";
        Option1 = "True";
        Duplex = "DuplexNoTumble";
      };
    }
  ];

  # System policy covers existing/unmanaged profiles too. Enrollment still
  # requires signing in; never disconnect accounts or delete browser data here.
  programs.firefox.policies.Preferences."identity.sync.tokenserver.uri" = {
    Value = "https://fxsync.home.arpa/1.0/sync/1.5";
    Status = "locked";
  };

  # LAN cache: pin the key obtained over authenticated SSH at provisioning.
  # Upload credentials live only in the private Attic client config.
  # Off-LAN, MagicDNS cannot resolve home.arpa and 10.8.0.0/24 is unrouted,
  # so pin Attic to mireo's Tailscale IP (Caddy @lan allows 100.64.0.0/10
  # and tailscale0:443 is open on mireo). At home this hairpins via the
  # tailnet instead of the LAN path — fine for a binary cache.
  networking.extraHosts = "100.97.199.70 attic.home.arpa attic";

  # nixpkgs marks CLion 2026.2.4.1 insecure (bundled libs); pin-allow it
  # explicitly (same pattern as jitsi-meet on mireo), re-check on flake update.
  nixpkgs.config.permittedInsecurePackages = [ "clion-2026.2.4.1" ];

  nix.settings = {
    substituters = [ "https://attic.home.arpa/homelab" ];
    trusted-public-keys = [ "homelab:/F+n2movAHVBQ2i7Xe97/IUZxCPeHqd5Ai0ca+EhUBY=" ];
  };
}
