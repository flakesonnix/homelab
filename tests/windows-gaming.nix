{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  xml = host.environment.etc."libvirt/qemu/windows-gaming.xml".source;
  gpuSwitch = builtins.head (
    lib.filter (p: p ? name && lib.hasPrefix "gpu-switch" p.name) host.environment.systemPackages
  );
in
assert host.virtualisation.libvirtd.enable;
assert host.virtualisation.libvirtd.qemu.swtpm.enable;
assert host.virtualisation.libvirtd.allowedBridges == [ "br0" ];
assert (import ../hosts/mireo/vm-ips.nix).windows-gaming == "10.8.0.40";
assert host.systemd.services ? windows-gaming-provision;
assert lib.elem "multi-user.target" host.systemd.services.windows-gaming-provision.wantedBy;
# Linux gaming VM carries the full Sunshine TCP set incl. Web UI 47990.
assert lib.elem 47990 host.microvm.vms.gaming.config.config.networking.firewall.allowedTCPPorts;
# Moonlight client present on p53.
assert
  lib.any
    (p: p ? name && lib.hasPrefix "moonlight-qt" p.name)
    self.nixosConfigurations.p53.config.environment.systemPackages;
pkgs.runCommand "windows-gaming" { nativeBuildInputs = [ pkgs.libxml2 pkgs.gnugrep ]; } ''
  xmllint --noout ${xml}
  grep -q "<memory unit='MiB'>12288</memory>" ${xml}
  grep -q "<vcpu placement='static'>4</vcpu>" ${xml}
  grep -q "machine='q35'" ${xml}
  grep -q "mode='host-passthrough'" ${xml}
  grep -q "loader readonly='yes' secure='yes' type='pflash'" ${xml}
  grep -q "nvram template='/var/lib/libvirt/firmware/OVMF_VARS.ms.fd'" ${xml}
  grep -q "<tpm model='tpm-crb'>" ${xml}
  grep -q "<backend type='emulator' version='2.0'/>" ${xml}
  grep -q "<mac address='02:00:00:10:08:28'/>" ${xml}
  grep -q "<source bridge='br0'/>" ${xml}
  grep -q "bus='0x01' slot='0x00' function='0x0'" ${xml}
  grep -q "bus='0x01' slot='0x00' function='0x1'" ${xml}
  grep -q "multifunction='on'" ${xml}
  grep -q "/var/lib/libvirt/images/windows-gaming.qcow2" ${xml}
  grep -q "/var/lib/libvirt/isos/Win11.iso" ${xml}
  # Never autostart: gpu-switch windows owns the GPU exclusively.
  ! grep -q "<autostart" ${xml}
  # Untrusted-guest hardening: anti-spoof filter, no SPICE clipboard/file
  # transfer, no unused guest-agent channel, no host shares into the guest.
  grep -q "<filterref filter='clean-traffic'>" ${xml}
  grep -q "<clipboard copypaste='no'/>" ${xml}
  grep -q "<filetransfer enable='no'/>" ${xml}
  ! grep -q "org.qemu.guest_agent" ${xml}
  ! grep -q "<filesystem" ${xml}
  grep -q "windows-gaming" ${gpuSwitch}/bin/gpu-switch
  grep -q "stop_windows_domain" ${gpuSwitch}/bin/gpu-switch
  touch "$out"
''
