{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.devops.config.config;
  p53 = self.nixosConfigurations.p53.config;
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
# 5. Every secret hydra-secrets-setup stages from the virtiofs share
#    must also be DECLARED as a sops secret on the mireo host
#    (data/hosts/mireo/services.nix) — the encrypted key existing in
#    secrets.yaml is not enough, sops-nix only decrypts declared
#    secrets. devops/hydra-admin-password was undeclared (2026-12-24:
#    install "cannot stat" -> start-limit-hit -> hydra-server dead,
#    WebUI 502, queue-runner never built the nixbsd-p53 jobs).
# 6. hydra-declarative-project runs hydra-create-user from the Hydra
#    package by absolute path — the unit's PATH only carries curl/jq,
#    a bare `hydra-create-user` exits 127.
# 7. Current Hydra queue runner ignores Nix build-machine files
#    (services.hydra.buildMachinesFiles removed): builders run
#    services.hydra-builder and dial OUT via gRPC to
#    queueRunner.grpc (bind 0.0.0.0:50051, tokenPaths auth). With the
#    old nix.buildMachines/SSH config the runner had machinesCount=0
#    and aborted every nixbsd-p53 step as "unsupported" (2026-12-24).
#    The p53 builder must advertise x86_64-freebsd (drv `system` of
#    the cross target) or FreeBSD steps match no machine either.
# 8. Guest Nix DB lived on the tmpfs rootfs: forgotten at every VM
#    reboot, evaluator-materialised .drvs unregistered -> queue
#    runner aborts fresh builds as "GC'ed". Bind-mount the DB onto
#    the writable store overlay volume (nix-var-db-setup + mount).
# 9. woodpecker-server restart-looped with 200/CHDIR: upstream
#    DynamicUser+StateDirectoryMode=0700 vs root-owned 0750 server/
#    dir on the volume. Static woodpecker user (like the agent) +
#    post-mount chown in woodpecker-secrets-setup.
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
# Overlay filled 100% within a day of nixbsd uploads (32G): spec size
# must stay ahead of the live-grown image, guest GC reclaims weekly.
assert lib.any (
  volume: volume.image == "hydra-nix-overlay.img" && volume.size == 65536
) guest.microvm.volumes;
assert guest.nix.gc.automatic;
assert lib.hasInfix "--delete-older-than 14d" guest.nix.gc.options;
assert guest.systemd.services.nix-daemon.enable;
assert guest.systemd.sockets.nix-daemon.enable;
assert
  toString guest.lucy.services.hydra.builderTokenFile == "/run/hydra-secrets/hydra-builder-token";
assert lib.hasInfix
  "install -D -o hydra-queue-runner -g hydra -m0440 /run/secrets/devops/hydra-builder-token /run/hydra-secrets/hydra-builder-token"
  setupScript;
# Failure mode 7: runner must be reachable + authenticated for builders.
assert guest.services.hydra.queueRunner.grpc.address == "0.0.0.0";
assert lib.elem 50051 guest.networking.firewall.allowedTCPPorts;
assert
  map toString guest.services.hydra.queueRunner.settings.tokenPaths == [
    "/run/hydra-secrets/hydra-builder-token"
  ];
assert host.sops.secrets ? "devops/hydra-builder-token";
# Builder side (p53): gRPC agent advertising the FreeBSD cross target.
assert p53.services.hydra-builder.enable;
assert p53.services.hydra-builder.queueRunnerAddr == "http://10.8.0.17:50051";
assert lib.elem "x86_64-freebsd" p53.services.hydra-builder.settings.systems;
assert lib.elem "x86_64-linux" p53.services.hydra-builder.settings.systems;
assert p53.sops.secrets ? "devops/hydra-builder-token";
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
assert lib.hasInfix "/bin/hydra-create-user lucy"
  guest.systemd.services.hydra-declarative-project.script;
# Failure mode 5: staged secrets must be declared on the mireo host.
assert host.sops.secrets ? "devops/hydra-admin-password";
assert lib.hasInfix "http://127.0.0.1:3000/project/nixbsd-p53"
  guest.systemd.services.hydra-declarative-project.script;
# Failure mode 8: Nix DB persisted on the overlay volume.
assert lib.any (
  m: m.where == "/nix/var/nix/db" && m.what == "/nix/.rw-store/var/nix/db" && m.type == "none"
) guest.systemd.mounts;
assert guest.systemd.services ? "nix-var-db-setup";
assert lib.hasInfix "install -d -m 0755 /nix/.rw-store/var/nix/db"
  guest.systemd.services.nix-var-db-setup.script;
# Failure mode 9: woodpecker-server runs as static user, dirs chowned
# after the volume mount by woodpecker-secrets-setup.
assert guest.systemd.services.woodpecker-server.serviceConfig.User == "woodpecker";
assert guest.systemd.services.woodpecker-server.serviceConfig.DynamicUser == false;
assert lib.hasInfix "install -d -o woodpecker -g woodpecker -m0750 /data/woodpecker/server"
  guest.systemd.services.woodpecker-secrets-setup.script;
assert lib.elem "/data/woodpecker/server"
  guest.systemd.services.woodpecker-server.serviceConfig.ReadWritePaths;
# Agent healthcheck must not steal Hydra's :3000 (boot race, loser
# restart-loops on "Address already in use").
assert
  guest.systemd.services.woodpecker-agent-local.environment.WOODPECKER_HEALTHCHECK_ADDR
  == "127.0.0.1:3001";
pkgs.runCommand "hydra-check" { } ''
  touch "$out"
''
