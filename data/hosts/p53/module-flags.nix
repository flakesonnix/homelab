{
  # dwl-scroll stays installed and selectable in SDDM; the macOS-inspired
  # Plasma profile (dark theme, default accent) is the default session.
  # See docs/modules.tex for the Qt/Kvantum workaround.
  lucy.dwlScroll.enable = true;
  lucy.plasma.enable = true;
  lucy.plasma.macos.enable = true;

  # SDDM (Wayland greeter) instead of GDM. The plasma module forces GDM off
  # and sets the default session; macos.defaultSession wins with "plasma".
  # Fingerprint login at the greeter: the plasma module's sddm branch sets
  # fprintAuth on the sddm PAM service (GDM's gdm-fingerprint stack no
  # longer applies); the password stays as fallback.
  lucy.plasma.displayManager = "sddm";
  services.xserver.enable = true;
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
  # Enables fprintd + PAM fprintAuth (sufficient) for sudo/su/polkit/login;
  # SDDM greeter fingerprint is enabled via security.pam.services.sddm
  # above (password stays as fallback). Enroll after rebuild with
  # `fprintd-enroll`. Note: LUKS unlock at boot and keyring unlock still
  # need the password.
  services.fprintd.enable = true;

  # Desktop fonts and common UI tools.
  lucy.fonts.inter = true;
  lucy.pwvucontrol = true;
}
