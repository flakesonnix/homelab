{
  pkgs,
  lib,
  self,
  microvm,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB;

  # ---- microvm stable host keys (no rotation on rebuild) ----
  hostKeysCfg = nixosEval [
    microvm.nixosModules.microvm
    (import ../../hosts/mireo/microvm-base.nix {
      name = "testvm";
      ip = "10.8.0.99";
      interfaceId = "vm-testvm";
    })
  ];
  checkMicrovmHostKeys =
    forceB (
      hostKeysCfg.services.openssh.hostKeys == [
        {
          path = "/run/vm-host-keys/ssh_host_ed25519_key";
          type = "ed25519";
        }
      ]
    ) "microvm: stable hostKeys replace ephemeral defaults"
    && forceB (lib.any (
      s:
      s.tag == "ssh-host-keys"
      && s.source == "/var/lib/microvms/testvm/ssh-host-keys"
      && s.mountPoint == "/run/vm-host-keys"
      && s.readOnly
    ) hostKeysCfg.microvm.shares) "microvm: per-VM host key share is read-only";

  # ---- microvm virtiofsd settle gate (no QEMU-vs-socket race) ----
  waitCfg = nixosEval [
    microvm.nixosModules.host
    ../../hosts/mireo/microvm-wait.nix
    ../../hosts/mireo/dns-microvm.nix
    ../../modules/nixos/dns-adguard.nix
  ];
  checkMicrovmWait =
    forceB (
      waitCfg.systemd.services."microvm@dns".serviceConfig.ExecStartPre != [ ]
    ) "microvm: dns gated on settled virtiofsd"
    && forceB (lib.any (c: lib.hasInfix "microvm-wait-virtiofsd dns" c)
      waitCfg.systemd.services."microvm@dns".serviceConfig.ExecStartPre
    ) "microvm: gate passes the VM name"
    && forceB (lib.hasInfix "/proc/net/unix" (builtins.readFile ../../hosts/mireo/microvm-wait.nix)) "microvm: bound sockets read from kernel (connect-probes suicide virtiofsd)"
    && forceB (
      !(lib.hasInfix "UNIX-CONNECT" (builtins.readFile ../../hosts/mireo/microvm-wait.nix))
    ) "microvm: no connect-probes (killed all daemons, 2026-10-06)"
    && forceB (lib.hasInfix "--job-mode=ignore-requirements" (builtins.readFile ../../hosts/mireo/microvm-wait.nix)) "microvm: gate restart ignores requirements (plain restart stops the gated unit itself via Requires, fail loop 2026-10-11)"
    && forceB (
      !(lib.hasInfix "supervisorctl" (builtins.readFile ../../hosts/mireo/microvm-wait.nix))
    ) "microvm: no supervisorctl (unusable without section, failed all VMs)"
    && forceB (
      !(lib.hasInfix "awk" (builtins.readFile ../../hosts/mireo/microvm-wait.nix))
    ) "microvm: no tools outside unit PATH (gawk missing failed all VMs, 2026-10-06)";
in
{
  inherit
    hostKeysCfg
    checkMicrovmHostKeys
    waitCfg
    checkMicrovmWait
    ;
}
