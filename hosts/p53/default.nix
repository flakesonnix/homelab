{
  config,
  inputs,
  nixos-hardware,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./host.nix
    nixos-hardware.nixosModules.lenovo-thinkpad-p53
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

  lucy.dwlScroll.terminalPackage = inputs.meowscroll.lib.stWaylandFor pkgs config.homeEnv.lucy.alacrittySettings;
  environment.systemPackages = [
    config.lucy.dwlScroll.terminalPackage
    pkgs.xdg-terminal-exec
    (pkgs.callPackage ../../pkgs/meow { })
  ];

  # Kein /mnt/data mehr: die frühere 2TB-Daten-NVMe (LUKS "data") wird nicht
  # mehr als NixOS-Datengrab genutzt (crypttab-Eintrag + Keyfile obsolet).

  # Periodischer TRIM für ext4 auf der Root-NVMe (LUKS-dm discards).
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
