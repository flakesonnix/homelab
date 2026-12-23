{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.devops.config.config;
  setupScript = guest.systemd.services.hydra-secrets-setup.script;
in
# Hydra must be able to start in the devops microVM. Both failure modes
# from 2026-12-23 are pinned here:
# 1. postgresql.service died with 226/NAMESPACE because its data dir
#    /data/hydra/postgresql was never created (RequiresMountsFor).
# 2. Every Hydra unit Requires nix-daemon.socket, which microvm.nix
#    masks (mkDefault false) without a writable store overlay.
assert guest.services.hydra.enable;
assert guest.services.postgresql.enable;
assert guest.services.postgresql.dataDir == "/data/hydra/postgresql";
assert lib.elem "d /data/hydra/postgresql 0700 postgres postgres - -" guest.systemd.tmpfiles.rules;
assert lib.elem "hydra" guest.users.users.postgres.extraGroups;
assert lib.elem "postgresql.service" guest.systemd.services.hydra-secrets-setup.before;
assert lib.hasInfix "install -d -o postgres -g postgres -m0700 /data/hydra/postgresql" setupScript;
assert lib.hasInfix "devops/hydra-ldap-bindpw is missing" setupScript;
assert guest.microvm.writableStoreOverlay == "/nix/.rw-store";
assert lib.any (
  volume: volume.image == "hydra-nix-overlay.img" && volume.mountPoint == "/nix/.rw-store"
) guest.microvm.volumes;
assert guest.systemd.services.nix-daemon.enable;
assert guest.systemd.sockets.nix-daemon.enable;
pkgs.runCommand "hydra-check" { } ''
  touch "$out"
''
