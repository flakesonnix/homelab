{
  # dwl-scroll stays the default; Plasma is installed and selectable in GDM.
  # See docs/modules.tex for the Qt/Kvantum workaround.
  lucy.dwlScroll.enable = true;
  lucy.plasma.enable = true;

  # Keep GDM (and its fingerprint login), default to the known-good session.
  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.displayManager.defaultSession = "dwl-scroll";
  services.pulseaudio.enable = false;

  # Desktop services previously pulled in by the GNOME module and still used
  # by dwl's GTK portals, settings and local discovery.
  programs.dconf.enable = true;
  programs.firefox.enable = true;
  services.gvfs.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # Sunshine Game-Streaming (Moonlight), Firewall + Autostart an.
  lucy.sunshine.enable = true;

  # Quadro T1000 (Turing): 580 beibehalten, wie auf dem P53 verifiziert.
  # Intel treibt das Display, Nvidia per `nvidia-offload` / NVENC (Sunshine).
  lucy.nvidia.enable = true;
  lucy.nvidia.legacy580 = true;
  lucy.nvidia.prime = true;
  lucy.nvidia.intelBusId = "PCI:0:2:0";
  lucy.nvidia.nvidiaBusId = "PCI:1:0:0";

  lucy.waydroid.enable = true;

  # Smartcard reader (PC/SC via pcscd; ccid plugin + udev rules included).
  services.pcscd.enable = true;

  # Fingerprint reader (Synaptics 06cb:00bd, libfprint prometheus driver).
  # Enables fprintd + PAM fprintAuth (sufficient) for sudo/su/polkit/login
  # and GDM's gdm-fingerprint stack automatically (password stays as
  # fallback). Enroll after rebuild with `fprintd-enroll`. Note: LUKS unlock
  # at boot and keyring unlock still need the password.
  services.fprintd.enable = true;

  # Desktop fonts and common UI tools.
  lucy.fonts.inter = true;
  lucy.pwvucontrol = true;
}
