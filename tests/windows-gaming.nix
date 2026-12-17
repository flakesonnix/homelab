{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  xml = host.environment.etc."libvirt/qemu/windows-gaming.xml".source;
  gpuSwitches = lib.filter (
    p: p ? name && lib.hasPrefix "gpu-switch" p.name
  ) host.environment.systemPackages;
  gpuSwitch = builtins.head gpuSwitches;
  provision = host.systemd.services.windows-gaming-provision;
  p53 = self.nixosConfigurations.p53.config;
in
assert host.virtualisation.libvirtd.enable;
assert host.virtualisation.libvirtd.qemu.swtpm.enable;
assert host.virtualisation.libvirtd.allowedBridges == [ "br0" ];
assert (import ../hosts/mireo/vm-ips.nix).windows-gaming == "10.8.0.40";
assert lib.elem "02:00:00:10:08:28,10.8.0.40,windows-gaming"
  host.services.dnsmasq.settings.dhcp-host;
assert host.systemd.services ? windows-gaming-provision;
assert lib.elem "multi-user.target" provision.wantedBy;
assert provision.serviceConfig.Type == "oneshot" && provision.serviceConfig.RemainAfterExit;
assert lib.elem "libvirtd.service" provision.after && lib.elem "libvirtd.service" provision.wants;
assert lib.hasInfix "qemu-img create -f qcow2" provision.script;
assert lib.hasInfix "200G" provision.script;
assert lib.hasInfix "xorriso" provision.script && lib.hasInfix "virtio-win.iso" provision.script;
assert lib.hasInfix "virsh" provision.script && lib.hasInfix "define" provision.script;
assert lib.hasInfix "state-running" provision.script;
assert lib.hasInfix "Win11.iso" provision.script;
assert !(lib.hasInfix "logger -t" provision.script);
assert lib.any (
  r: lib.hasPrefix "L+ /var/lib/libvirt/firmware/OVMF_CODE.fd" r
) host.systemd.tmpfiles.rules;
assert lib.any (
  r: lib.hasPrefix "L+ /var/lib/libvirt/firmware/OVMF_VARS.ms.fd" r
) host.systemd.tmpfiles.rules;
assert lib.any (
  r: lib.hasPrefix "L+ /var/lib/libvirt/firmware/OVMF_CODE.fd" r && lib.hasInfix "/FV/OVMF_CODE.fd" r
) host.systemd.tmpfiles.rules;
assert lib.any (
  r:
  lib.hasPrefix "L+ /var/lib/libvirt/firmware/OVMF_VARS.ms.fd" r
  && lib.hasInfix "/FV/OVMF_VARS.ms.fd" r
) host.systemd.tmpfiles.rules;
# Linux gaming VM carries the full Sunshine port sets (TCP incl. Web UI
# 47990; UDP incl. mDNS 5353 from the guest base).
assert
  host.microvm.vms.gaming.config.config.networking.firewall.allowedTCPPorts == [
    22
    47984
    47989
    47990
    48010
  ];
assert lib.all
  (port: lib.elem port host.microvm.vms.gaming.config.config.networking.firewall.allowedUDPPorts)
  [
    47998
    47999
    48000
    48002
    48010
  ];
# Moonlight client on p53 (system profile or home packages).
assert
  (lib.any (p: p ? name && lib.hasPrefix "moonlight-qt" p.name) p53.environment.systemPackages)
  || (lib.any (
    p: p ? name && lib.hasPrefix "moonlight-qt" p.name
  ) p53.home-manager.users.lucy.home.packages);
# Exactly one gpu-switch derivation in the mireo system profile.
assert lib.length gpuSwitches == 1;
pkgs.runCommand "windows-gaming"
  {
    nativeBuildInputs = [
      pkgs.libxml2
      pkgs.libvirt
      pkgs.gnugrep
    ];
  }
  ''
    xmllint --noout ${xml}
    virt-xml-validate ${xml} domain
    grep -q "<memory unit='MiB'>12288</memory>" ${xml}
    grep -q "<currentMemory unit='MiB'>12288</currentMemory>" ${xml}
    grep -q "<vcpu placement='static'>4</vcpu>" ${xml}
    grep -q "machine='q35'" ${xml}
    grep -q "mode='host-passthrough'" ${xml}
    grep -q "<loader readonly='yes' secure='yes' type='pflash'>/var/lib/libvirt/firmware/OVMF_CODE.fd</loader>" ${xml}
    grep -q "<nvram template='/var/lib/libvirt/firmware/OVMF_VARS.ms.fd'>/var/lib/libvirt/qemu/nvram/windows-gaming_VARS.fd</nvram>" ${xml}
    grep -q "<smm state='on'/>" ${xml}
    grep -q "<tpm model='tpm-crb'>" ${xml}
    grep -q "<backend type='emulator' version='2.0'/>" ${xml}
    grep -q "<mac address='02:00:00:10:08:28'/>" ${xml}
    grep -q "<source bridge='br0'/>" ${xml}
    grep -q "device='disk'" ${xml}
    grep -q "type='qcow2'" ${xml}
    grep -q "<target dev='vda' bus='virtio'/>" ${xml}
    test "$(grep -c "device='cdrom'" ${xml})" = 2
    grep -q "/var/lib/libvirt/isos/Win11.iso" ${xml}
    grep -q "/var/lib/libvirt/isos/virtio-win.iso" ${xml}
    grep -q "<target dev='sda' bus='sata'/>" ${xml}
    grep -q "<target dev='sdb' bus='sata'/>" ${xml}
    grep -q "bus='0x01' slot='0x00' function='0x0'" ${xml}
    grep -q "bus='0x01' slot='0x00' function='0x1'" ${xml}
    grep -q "multifunction='on'" ${xml}
    grep -q "managed='no'" ${xml}
    grep -q "<backend model='random'>/dev/urandom</backend>" ${xml}
    grep -q "<stimer state='on'>" ${xml}
    grep -q "<vpindex state='on'/>" ${xml}
    grep -q "<driver name='vfio'/>" ${xml}
    grep -q "/var/lib/libvirt/images/windows-gaming.qcow2" ${xml}
    grep -q "<listen type='address' address='127.0.0.1'/>" ${xml}
    grep -q "<memballoon model='virtio'/>" ${xml}
    # Never autostart: gpu-switch windows owns the GPU exclusively.
    ! grep -q "<autostart" ${xml}
    # Untrusted-guest hardening: anti-spoof filter, no SPICE clipboard/file
    # transfer, no unused guest-agent channel, no host shares into the guest.
    grep -q "<filterref filter='clean-traffic'>" ${xml}
    grep -q "<clipboard copypaste='no'/>" ${xml}
    grep -q "<filetransfer enable='no'/>" ${xml}
    ! grep -q "org.qemu.guest_agent" ${xml}
    ! grep -q "<filesystem" ${xml}
    # gpu-switch: windows branch, guards, rollback, domain stop call sites.
    grep -q "windows-gaming" ${gpuSwitch}/bin/gpu-switch
    grep -q 'elif \[ "$mode" = windows \]' ${gpuSwitch}/bin/gpu-switch
    grep -q "Win11.iso" ${gpuSwitch}/bin/gpu-switch
    grep -q "dominfo windows-gaming" ${gpuSwitch}/bin/gpu-switch
    grep -q "virsh start windows-gaming" ${gpuSwitch}/bin/gpu-switch
    grep -q "stop_windows_domain" ${gpuSwitch}/bin/gpu-switch
    test "$(grep -c 'stop_windows_domain' ${gpuSwitch}/bin/gpu-switch)" -ge 3
    touch "$out"
  ''
