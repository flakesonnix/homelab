{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Upstream dwl 0.8 (the pinned nixpkgs-freebsd fork has no dwl 0.9):
  # dwl-scroll's 0.9 patches do not apply here, so this is stock dwl
  # with p53's commands (foot terminal, fuzzel launcher, swaylock).
  dwlPkg = pkgs.dwl.override {
    configH = pkgs.replaceVars ./dwl-config.h.in {
      terminal = "${pkgs.foot}/bin/foot";
      launcher = "${pkgs.fuzzel}/bin/fuzzel";
      locker = "${pkgs.swaylock}/bin/swaylock";
    };
  };

  # Graphical session started by greetd after PAM login on ttyv0.
  # No systemd user session on FreeBSD: session dbus is a private
  # dbus-launch daemon, seat access goes through seatd.
  dwlSession = pkgs.writeShellScript "dwl-session" ''
    export PATH="/run/current-system/sw/bin:$PATH"
    export XDG_SESSION_TYPE=wayland
    export XDG_CURRENT_DESKTOP=dwl
    export LIBSEAT_BACKEND=seatd
    export SEATD_SOCKPATH=/run/seatd.sock
    eval "$(${pkgs.dbus}/bin/dbus-launch --sh-syntax)"
    ${pkgs.swayidle}/bin/swayidle -w \
      timeout 300 '${pkgs.swaylock}/bin/swaylock -f' \
      before-sleep '${pkgs.swaylock}/bin/swaylock -f' &
    exec ${dwlPkg}/bin/dwl
  '';
in
{
  nixpkgs.hostPlatform = "x86_64-freebsd";
  system.stateVersion = "26.11";
  networking.hostName = "p53-nixbsd";
  networking.dhcpcd.wait = "background";
  environment.etc.localtime.source = "${pkgs.tzdata}/share/zoneinfo/Europe/Berlin";

  boot.loader.stand-freebsd.enable = true;

  fileSystems."/" = {
    device = "/dev/gpt/nixos";
    fsType = "ufs";
  };
  fileSystems."/boot" = {
    device = "/dev/msdosfs/ESP";
    fsType = "msdosfs";
  };

  # greetd/foot/fuzzel/swaylock declare linux-only meta.platforms
  # upstream, but their FreeBSD dependencies in this pin are real
  # (pam = FreeBSD libpam, wlroots 0.19). Without this, eval refuses
  # them outright; buildability is verified per package, not by meta.
  nixpkgs.config.allowUnsupportedSystem = true;

  # hardware.opengl pulls drm-kmod firmware (unfree binary firmware);
  # allow exactly that class, nothing else unfree.
  nixpkgs.config.allowUnfreePredicate =
    pkg: ((pkg.meta or { }).sourceProvenance or [ ]) == [ lib.sourceTypes.binaryFirmware ];

  # lua 5.4 (libinput tooling dep of wlroots/dwl): upstream Makefile's
  # freebsd target hardcodes CC="cc" and linux readline flags, which
  # cannot cross-build. See patches/lua-5.4-freebsd.patch.
  nixpkgs.overlays = [
    (final: prev: {
      lua5_4 = prev.lua5_4.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/lua-5.4-freebsd.patch ];
      });
      # mesa deps broken in the fork: libudev-zero includes glibc-only
      # <sys/sysmacros.h> (FreeBSD declares major/minor in sys/types.h,
      # already included); lm-sensors' dep generation dies on headers
      # missing from the cross sysroot — -MP makes them phony targets.
      libudev-zero = prev.libudev-zero.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/libudev-zero-sysmacros.patch ];
      });
      lm_sensors = prev.lm_sensors.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/lm-sensors-dep-mp.patch ];
      });
      # greetd: prctl(PR_SET_PDEATHSIG) is Linux-only and called
      # unconditionally; no-op it on FreeBSD (see patch). Its pam_sys
      # crate also links -lpam_misc, which the fork's libpam subset
      # does not ship (FreeBSD libpam itself carries the pam_misc_*
      # env functions), so provide an empty stub library for the link.
      greetd = prev.greetd.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/greetd-freebsd-prctl.patch ];
        buildInputs = (old.buildInputs or [ ]) ++ [
          (final.runCommand "libpam_misc-stub" { } ''
            mkdir -p $out/lib
            ${final.stdenv.cc}/bin/${final.stdenv.cc.targetPrefix}cc \
              -shared -o $out/lib/libpam_misc.so -xc /dev/null
            ln -s libpam_misc.so $out/lib/libpam_misc.so.6
          '')
        ];
      });
      # lerc (wlroots -> lcms2 -> libtiff): the fork's FreeBSD-only
      # fetchpatch from freebsd-ports is already upstream in 4.1.1
      # ("Reversed patch detected"); drop it.
      lerc = prev.lerc.overrideAttrs (_old: {
        patches = [ ];
      });
      # nixbsd's seatd module still installs sdnotify-wrapper, removed
      # from nixpkgs; seatd on FreeBSD rc does not use it, stub it out.
      sdnotify-wrapper = prev.writeShellScriptBin "sdnotify-wrapper" ''
        # stub: sd_notify is meaningless under FreeBSD rc
        exit 0
      '';
    })
  ];

  # Console-only bootstrap. Set passwords on first boot; SSH takes
  # lucy's p53 keys (copies of ../../keys/, kept in-tree because this
  # is a subflake) and root key-only. Password auth stays on so the
  # passwd-on-first-boot flow also works over SSH.
  users.mutableUsers = true;
  users.users.root.initialHashedPassword = "";
  users.users.lucy = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "seat"
    ];
    shell = pkgs.bashInteractive;
    initialHashedPassword = "!";
    openssh.authorizedKeys.keyFiles = [
      ./keys/lucy.pub
      ./keys/lucy_servers.pub
    ];
  };
  security.sudo.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = true;
    };
  };

  # --- Graphical session: greetd (agreety) on ttyv0 -> dwl -----------
  # Display manager autostart the FreeBSD way: init(8) spawns greetd
  # from /etc/ttys on ttyv0 (getty stays on ttyv1+ for rescue logins).
  # LightDM/SDDM modules exist upstream in nixbsd but their packages
  # do not evaluate on this pin (lightdm: "Don't know how to run
  # x86_64-unknown-freebsd executables"); greetd builds against the
  # FreeBSD libpam and needs no X server.
  services.seatd.enable = true;
  services.dbus.enable = true;
  security.polkit.enable = true;
  security.pam.services.greetd = { };
  security.pam.services.swaylock = { };
  hardware.opengl.enable = true;

  environment.etc."greetd/config.toml".text = ''
    [default_session]
    command = "${pkgs.greetd}/bin/agreety --cmd ${dwlSession}"
  '';

  environment.etc.ttys.text = lib.mkForce ''
    # name	getty				type	status	comments
    console	none				unknown	off secure
    ttyv0	"${pkgs.greetd}/bin/greetd -c /etc/greetd/config.toml"	xterm	on secure
    ttyv1	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifexists secure
    ttyv2	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifexists secure
    ttyv3	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifexists secure
    ttyv4	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifexists secure
    ttyv5	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifexists secure
    ttyu0	"${pkgs.freebsd.getty}/bin/getty 3wire"	vt100	onifconsole secure
    ttyu1	"${pkgs.freebsd.getty}/bin/getty 3wire"	vt100	onifconsole secure
    ttyu2	"${pkgs.freebsd.getty}/bin/getty 3wire"	vt100	onifconsole secure
    ttyu3	"${pkgs.freebsd.getty}/bin/getty 3wire"	vt100	onifconsole secure
    dcons	"${pkgs.freebsd.getty}/bin/getty std.115200"	vt100	off secure
    xc0	"${pkgs.freebsd.getty}/bin/getty Pc"		xterm	onifconsole secure
    rcons	"${pkgs.freebsd.getty}/bin/getty std.115200"	vt100	onifconsole secure
  '';

  fonts.packages = with pkgs; [
    iosevka
    nerd-fonts.symbols-only
    noto-fonts-color-emoji
  ];

  environment.systemPackages =
    with pkgs;
    [
      git
      vim
      htop
      hyfetch
      # dwl session stack (p53 dwl-scroll equivalents that build on
      # FreeBSD; waybar/firefox currently fail eval here, dwl-scroll
      # itself needs a dwl 0.9 rebase -- see README TODO)
      dwlPkg
      foot
      alacritty
      fuzzel
      swaylock
      swayidle
      grim
      slurp
      # shell/editor/cli from p53 (neovim excluded: its package runs
      # the target binary at eval time and this fork has no FreeBSD
      # emulator; emacs excluded: gtk -> gdk-pixbuf -> libtiff -> lerc
      # hits the fork's reversed lerc patch; vim above covers editing)
      bashInteractive
      tmux
      ripgrep
      fd
      fzf
      curl
    ]
    ++ [
      # greetd/agreety for the ttyv0 login prompt
      pkgs.greetd
    ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nixbsd.enableExtraSubstituters = false;

  virtualisation.vmVariant.virtualisation = {
    diskImage = "./${config.system.name}.qcow2";
    memorySize = 8192;
    cores = 4;
    rootSize = "32g";
    bootPartition = "/dev/msdosfs/ESP";
    # SSH from the p53 host into the VM: ssh -p 2222 lucy@127.0.0.1
    forwardPorts = [
      {
        from = "host";
        host.address = "127.0.0.1";
        host.port = 2222;
        guest.port = 22;
      }
    ];
    # virtio-gpu gives the guest a DRM device for wlroots (the std
    # VGA device has no FreeBSD DRM driver).
    qemu.options = [ "-device virtio-gpu-pci" ];
  };
}
