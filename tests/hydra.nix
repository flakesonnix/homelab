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
# Hydra must be able to start in the devops microVM. Failure modes from
# 2026-12-23 are pinned here:
# 1. postgresql.service died with 226/NAMESPACE because its data dir
#    /data/hydra/postgresql was never created (RequiresMountsFor).
# 2. Every Hydra unit Requires nix-daemon.socket, which microvm.nix
#    masks (mkDefault false) without a writable store overlay.
# 3. hydra-secrets-setup copied each secret onto itself in the read-only
#    virtiofs share (install same-file) and hit start-limit-hit, so no
#    Hydra unit ever started. Staging must target /run/hydra-secrets by
#    explicit filename.
# 4. Upstream hydra-init guards createuser/createdb with a .db-created
#    marker on the ephemeral rootfs while PGDATA persists on /data —
#    the marker must be symlinked onto the data volume, and the marker
#    target touched when role+DB already exist (hydra-db-marker).
assert guest.services.hydra.enable;
assert guest.services.postgresql.enable;
assert guest.services.postgresql.dataDir == "/data/hydra/postgresql";
assert lib.elem "d /data/hydra/postgresql 0700 postgres postgres - -" guest.systemd.tmpfiles.rules;
assert lib.elem "hydra" guest.users.users.postgres.extraGroups;
assert lib.elem "postgresql.service" guest.systemd.services.hydra-secrets-setup.before;
assert lib.hasInfix "install -d -o postgres -g postgres -m0700 /data/hydra/postgresql" setupScript;
assert guest.microvm.writableStoreOverlay == "/nix/.rw-store";
assert lib.any (
  volume: volume.image == "hydra-nix-overlay.img" && volume.mountPoint == "/nix/.rw-store"
) guest.microvm.volumes;
assert guest.systemd.services.nix-daemon.enable;
assert guest.systemd.sockets.nix-daemon.enable;
assert toString guest.lucy.services.hydra.builderKeyFile == "/run/hydra-secrets/hydra-builder-key";
assert lib.hasInfix
  "install -D -o hydra -g hydra -m0400 /run/secrets/devops/hydra-builder-key /run/hydra-secrets/hydra-builder-key"
  setupScript;
assert !lib.hasInfix "find /run/secrets/devops" setupScript;
assert lib.hasInfix "ln -sfn /data/hydra/.db-created /var/lib/hydra/.db-created" setupScript;
assert lib.elem "hydra-init.service" guest.systemd.services.hydra-db-marker.before;
assert lib.elem "postgresql.service" guest.systemd.services.hydra-db-marker.after;
assert lib.hasInfix "pg_roles" guest.systemd.services.hydra-db-marker.script;
assert lib.hasInfix "touch /data/hydra/.db-created" guest.systemd.services.hydra-db-marker.script;
# Declarative nixbsd-p53 project: provisioned on boot via the API, and
# the evaluator must be able to fetch/eval the flake from the share —
# without system nix features it dies on `nix flake metadata`, without a
# system gitconfig safe.directory libgit2 rejects the foreign-owned repo.
assert guest.lucy.services.hydra.declarativeProject.name == "nixbsd-p53";
assert guest.lucy.services.hydra.declarativeProject.declValue == "file:///run/hydra-src/nixbsd-p53";
assert
  toString guest.lucy.services.hydra.adminPasswordFile == "/run/hydra-secrets/hydra-admin-password";
assert lib.hasInfix
  "install -D -o hydra -g hydra -m0400 /run/secrets/devops/hydra-admin-password /run/hydra-secrets/hydra-admin-password"
  setupScript;
assert lib.elem "nix-command" guest.nix.settings.experimental-features;
assert lib.elem "flakes" guest.nix.settings.experimental-features;
assert lib.hasInfix "directory = /run/hydra-src/nixbsd-p53" guest.environment.etc.gitconfig.text;
assert guest.systemd.services.hydra-declarative-project.enable;
assert lib.elem "hydra-server.service" guest.systemd.services.hydra-declarative-project.after;
assert lib.hasInfix "hydra-create-user lucy"
  guest.systemd.services.hydra-declarative-project.script;
assert lib.hasInfix "http://127.0.0.1:3000/project/nixbsd-p53"
  guest.systemd.services.hydra-declarative-project.script;
pkgs.runCommand "hydra-check" { } ''
  touch "$out"
''
