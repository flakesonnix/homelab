{
  config,
  nixos-hardware,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./host.nix
    # Platte pendelt zwischen X270 und P50: beide ThinkPad-Profile laden.
    # Aktuell läuft die Kiste auf dem P50 (i7-6700HQ, Intel + Nouveau).
    nixos-hardware.nixosModules.lenovo-thinkpad-x270
    nixos-hardware.nixosModules.lenovo-thinkpad-p50
    # p53 ist ein Single-User-Laptop: lucy (wheel) darf run0/sudo ohne
    # interaktive polkit-Authentifizierung nutzen, damit
    # `nixos-rebuild switch` (-> sudo nix-env --set) nicht an
    # "Access denied: interactive authentication required" scheitert.
    ({ lib, ... }: {
      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (subject.local && subject.active && subject.isInGroup("wheel")) {
            return polkit.Result.YES;
          }
        });
      '';
    })
  ];

  lucy.dwlScroll.terminalPackage = pkgs.callPackage ../../pkgs/st-wayland {
    settings = config.home-manager.users.lucy.programs.alacritty.settings;
  };
  environment.systemPackages = [
    config.lucy.dwlScroll.terminalPackage
    pkgs.xdg-terminal-exec
  ];

  # Datengrab: 2TB-NVMe (nvme0n1p1, LUKS "data") statt NFS von mireo.
  # Keyfile liegt auf der LUKS-verschlüsselten Root-Platte — systemd-cryptsetup
  # liest es laut crypttab zur Bootzeit, keine zweite Passphrasen-Eingabe.
  environment.etc."crypttab".text = ''
    data UUID=0a324dbc-b3f0-4e32-95b2-314f21ce3fbf /etc/cryptsetup-keys.d/data.key luks,discard
  '';

  systemd.tmpfiles.rules = [
    "d /mnt/data 0700 lucy users - -"
    "L /home/lucy/data - - - - /mnt/data"
  ];

  # Periodischer TRIM für ext4 auf NVMe; Discards gehen per crypttab durch LUKS.
  services.fstrim.enable = true;

  # NixOS generates shared module indexes; v4l2loopback's own depmod collides.
  boot.kernelPackages = pkgs.linuxPackages.extend (
    _: prev: {
      v4l2loopback = prev.v4l2loopback.overrideAttrs (old: {
        makeFlags = old.makeFlags ++ [ "DEPMOD=true" ];
      });
    }
  );
}
