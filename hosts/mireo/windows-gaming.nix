# Windows 11 gaming VM (libvirt/QEMU on br0) with the host GTX 1070
# passed through via VFIO — the Windows counterpart to the Linux gaming
# microVM (gaming-microvm.nix). Same GPU time-share contract (gpu.nix):
# only one consumer holds 01:00.0 at a time, `gpu-switch windows|gaming|
# ollama` swaps the driver binding and starts the matching consumer.
# The domain is defined declaratively but NEVER autostarted, and the
# ISO/disk provisioning below creates files only — Windows itself is
# installed interactively (see wiki dienste/gaming).
#
# Status 2026-12-16: scaffolding complete, install pending operator
# steps (place Win11.iso, boot via SPICE, load virtio drivers). Known
# unproven points: Pascal VFIO reset across libvirt start/stop cycles,
# Secure Boot enrolled-keys acceptance by Win11 Setup (OVMFFull
# template is used, but the first boot is the real test), swtpm on a
# host without a physical TPM (libvirt 243/CREDENTIALS history).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "windows-gaming";
  # 12 GiB / 4 vCPU on-demand: mireo has 30 GiB RAM total, ~17 GiB are
  # declared to always-on microVMs, so the 12-16 GiB target can only be
  # met at the low end while everything else stays up. Never run this
  # together with the Linux gaming VM (same GPU, see gpu-switch).
  memMiB = 12288;
  vcpu = 4;
  diskSize = "200G";
  firmwareDir = "/var/lib/libvirt/firmware";
  imagesDir = "/var/lib/libvirt/images";
  isosDir = "/var/lib/libvirt/isos";
  nvramDir = "/var/lib/libvirt/qemu/nvram";
  winIso = "${isosDir}/Win11.iso";
  virtioIso = "${isosDir}/virtio-win.iso";
  diskImage = "${imagesDir}/windows-gaming.qcow2";

  # OVMF with Microsoft keys enrolled (Secure Boot + TPM support, 4M).
  # QEMU's bundled edk2 descriptors ship an UNENROLLED vars template,
  # which Win11 Setup may reject. Raw /nix/store paths must not land in
  # the persistent domain XML (they vanish on GC/update), so tmpfiles
  # symlinks stable paths to the current store files.
  ovmfCodeStable = "${firmwareDir}/OVMF_CODE.fd";
  ovmfVarsStable = "${firmwareDir}/OVMF_VARS.ms.fd";

  domainXml = pkgs.writeText "${domain}.xml" ''
    <domain type='kvm'>
      <name>${domain}</name>
      <memory unit='MiB'>${toString memMiB}</memory>
      <currentMemory unit='MiB'>${toString memMiB}</currentMemory>
      <vcpu placement='static'>${toString vcpu}</vcpu>
      <os>
        <type arch='x86_64' machine='q35'>hvm</type>
        <loader readonly='yes' secure='yes' type='pflash'>${ovmfCodeStable}</loader>
        <nvram template='${ovmfVarsStable}'>${nvramDir}/${domain}_VARS.fd</nvram>
        <boot dev='cdrom'/>
        <boot dev='hd'/>
      </os>
      <features>
        <acpi/>
        <apic/>
        <hyperv mode='custom'>
          <relaxed state='on'/>
          <spinlocks state='on' retries='8191'/>
          <vapic state='on'/>
          <synic state='on'/>
          <stimer state='on'>
            <direct state='on'/>
          </stimer>
          <frequencies state='on'/>
          <vpindex state='on'/>
          <tlbflush state='on'/>
          <ipi state='on'/>
        </hyperv>
        <smm state='on'/>
        <ioapic driver='kvm'/>
      </features>
      <cpu mode='host-passthrough' check='none' migratable='off'/>
      <clock offset='localtime'>
        <timer name='rtc' tickpolicy='catchup'/>
        <timer name='pit' tickpolicy='delay'/>
        <timer name='hypervclock' present='yes'/>
        <timer name='hpet' present='no'/>
      </clock>
      <on_poweroff>destroy</on_poweroff>
      <on_reboot>restart</on_reboot>
      <on_crash>destroy</on_crash>
      <pm>
        <suspend-to-mem enabled='no'/>
        <suspend-to-disk enabled='no'/>
      </pm>
      <devices>
        <disk type='file' device='disk'>
          <driver name='qemu' type='qcow2' cache='writeback'/>
          <source file='${diskImage}'/>
          <target dev='vda' bus='virtio'/>
        </disk>
        <disk type='file' device='cdrom'>
          <driver name='qemu' type='raw'/>
          <source file='${winIso}'/>
          <target dev='sda' bus='sata'/>
          <readonly/>
        </disk>
        <disk type='file' device='cdrom'>
          <driver name='qemu' type='raw'/>
          <source file='${virtioIso}'/>
          <target dev='sdb' bus='sata'/>
          <readonly/>
        </disk>
        <interface type='bridge'>
          <mac address='02:00:00:10:08:28'/>
          <source bridge='br0'/>
          <model type='virtio'/>
          <filterref filter='clean-traffic'>
            <parameter name='IP' value='10.8.0.40'/>
            <parameter name='IP6_ADDR' value='fd00:cafe:1::40'/>
            <parameter name='IP6_MASK' value='64'/>
          </filterref>
        </interface>
        <input type='tablet' bus='usb'/>
        <graphics type='spice' autoport='yes'>
          <listen type='address' address='127.0.0.1'/>
          <image compression='quic'/>
          <playback compression='on'/>
          <streaming mode='filter'/>
          <clipboard copypaste='no'/>
          <filetransfer enable='no'/>
        </graphics>
        <video>
          <model type='vga' vram='16384' heads='1' primary='yes'/>
        </video>
        <channel type='spicevmc'>
          <target type='virtio' name='com.redhat.spice.0'/>
        </channel>
        <rng model='virtio'>
          <backend model='random'>/dev/urandom</backend>
        </rng>
        <memballoon model='virtio'/>
        <tpm model='tpm-crb'>
          <backend type='emulator' version='2.0'/>
        </tpm>
        <hostdev mode='subsystem' type='pci' managed='no'>
          <driver name='vfio'/>
          <source>
            <address domain='0x0000' bus='0x01' slot='0x00' function='0x0'/>
          </source>
          <address type='pci' domain='0x0000' bus='0x04' slot='0x00' function='0x0' multifunction='on'/>
        </hostdev>
        <hostdev mode='subsystem' type='pci' managed='no'>
          <driver name='vfio'/>
          <source>
            <address domain='0x0000' bus='0x01' slot='0x00' function='0x1'/>
          </source>
          <address type='pci' domain='0x0000' bus='0x04' slot='0x00' function='0x1'/>
        </hostdev>
      </devices>
    </domain>
  '';
in
{
  assertions = [
    {
      assertion = config.virtualisation.libvirtd.enable;
      message = "windows-gaming requires libvirtd on mireo.";
    }
    {
      assertion = config.virtualisation.libvirtd.qemu.swtpm.enable;
      message = "windows-gaming requires the swtpm emulator (Win11 TPM 2.0; mireo has no physical TPM).";
    }
  ];

  environment.etc."libvirt/qemu/windows-gaming.xml".source = domainXml;

  systemd.tmpfiles.rules = [
    "L+ ${ovmfCodeStable} - - - - ${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd"
    "L+ ${ovmfVarsStable} - - - - ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.ms.fd"
    "d ${firmwareDir} 0700 root root - -"
    "d ${imagesDir} 0700 root root - -"
    "d ${isosDir} 0700 root root - -"
    "d ${nvramDir} 0700 root root - -"
  ];

  # Provision-once idiom (like the *-host-keys services): create the
  # disk and the virtio-win ISO if absent, then (re)define the domain.
  # Idempotent and never autostarting: gpu-switch starts the domain.
  # A missing Win11.iso is a warning, not a failure — define succeeds,
  # start fails until the operator places the verified ISO.
  systemd.services.windows-gaming-provision = {
    description = "Provision windows-gaming domain (disk, ISOs, libvirt define)";
    after = [ "libvirtd.service" ];
    wants = [ "libvirtd.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ProtectSystem = "strict";
      ReadWritePaths = [
        firmwareDir
        imagesDir
        isosDir
        nvramDir
        "/run/libvirt"
      ];
    };
    script = ''
      set -eu
      umask 077
      install -d -m 0700 ${firmwareDir} ${imagesDir} ${isosDir} ${nvramDir}
      if [ ! -s ${diskImage} ]; then
        ${pkgs.qemu_kvm}/bin/qemu-img create -f qcow2 ${diskImage} ${diskSize}
      elif ! ${pkgs.qemu_kvm}/bin/qemu-img info ${diskImage} >/dev/null 2>&1; then
        echo "windows-gaming-provision: WARNING ${diskImage} exists but is not a readable qcow2 — domain start will fail" >&2
      fi
      if [ ! -s ${virtioIso} ]; then
        # nixpkgs virtio-win ships the extracted tree, not an ISO.
        # Build to a temp file + atomic rename: a killed xorriso must
        # not leave a truncated non-empty ISO the -s guard never rebuilds.
        if ${pkgs.xorriso}/bin/xorriso -as mkisofs -volid VIRTIO-WIN -J -R \
          -o ${virtioIso}.tmp ${pkgs.virtio-win} >/dev/null 2>&1; then
          mv ${virtioIso}.tmp ${virtioIso}
        else
          rm -f ${virtioIso}.tmp
          echo "windows-gaming-provision: virtio-win ISO build failed — domain will not start" >&2
        fi
      fi
      if [ ! -s ${winIso} ]; then
        echo "windows-gaming-provision: WARNING ${winIso} missing — place the SHA256-verified Windows 11 ISO there, then use: gpu-switch windows" >&2
      fi
      # NOTE: echo (journal via stdout), not logger — util-linux is not
      # in the NixOS service PATH, and a 127 here aborted the script
      # before define under set -eu (V2/V3 critical).
      virsh() { ${pkgs.libvirt}/bin/virsh -c qemu:///system "$@"; }
      for _ in $(seq 1 30); do
        virsh list --name >/dev/null 2>&1 && break
        sleep 1
      done
      # Best-effort: a failed define must not fail the boot/switch
      # transaction (switch-to-configuration exits 4 on failed units).
      if ! virsh list --name >/dev/null 2>&1; then
        echo "windows-gaming-provision: libvirt unreachable after 30s — skipping define this run" >&2
      elif virsh list --state-running --state-paused --name | grep -qx ${domain}; then
        echo "windows-gaming-provision: domain running/paused — skipping define (XML changes apply at next start)"
      else
        virsh define ${domainXml} \
          || echo "windows-gaming-provision: virsh define failed (see above) — retry via: systemctl restart windows-gaming-provision" >&2
      fi
    '';
  };
}
