# DevOps microVM: Woodpecker + Hydra
# CI/CD build services.
{ pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "devops";
      ip = (import ./vm-ips.nix).woodpecker;
      mem = 4096;
      vcpu = 4;
      tcpPorts = [
        22
        80
        3000
        50051 # hydra-queue-runner gRPC (p53 hydra-builder dials in)
        8000 # Woodpecker server (mireo host Caddy proxies ci.gelbetasse.org here)
      ];
      volumes = [
        {
          image = "woodpecker-data.img";
          mountPoint = "/data/woodpecker";
          size = 1024;
          user = "woodpecker";
          group = "woodpecker";
        }
        {
          # microvm.nix only creates/truncates missing images — an existing
          # hydra-data.img keeps its creation size. When growing this,
          # also truncate the existing image on mireo and resize2fs in
          # the guest, or /data/hydra stays below Hydra's minimumDiskFree.
          image = "hydra-data.img";
          mountPoint = "/data/hydra";
          size = 16384;
          user = "hydra";
          group = "hydra";
        }
        {
          # Writable /nix/store overlay upper (see writableStoreOverlay
          # below). Build outputs from Hydra land here. 32G filled up
          # 100% within a day of nixbsd builds (uploaded NARs) —
          # grown live to 64G via truncate+VM restart+resize2fs on
          # 2026-12-24 (nix-var-db-setup re-runs resize2fs each boot,
          # so future spec bumps apply without manual steps); guest
          # nix.gc below keeps it from refilling.
          image = "hydra-nix-overlay.img";
          mountPoint = "/nix/.rw-store";
          size = 65536;
        }
      ];
      shares = [
        {
          # nixbsd-p53-Repo (Flake-Jobset-Quelle) + jobsets.json, read-only
          tag = "hydra-src";
          source = "/home/lucy/hydra-src";
          mountPoint = "/run/hydra-src";
          readOnly = true;
        }
        {
          tag = "devops-secrets";
          source = "/run/secrets/devops";
          mountPoint = "/run/secrets/devops";
          readOnly = true;
        }
      ];
      config = {
        # Without a writable store overlay microvm.nix masks nix-daemon
        # (mkDefault false: "nix-daemon works only with a writable
        # /nix/store"), and every Hydra unit Requires nix-daemon.socket
        # → Hydra can never start on the read-only host-store share.
        # Caveat (microvm.nix docs): the guest Nix DB lives on the tmpfs
        # rootfs and is forgotten on reboot; build outputs stay on the
        # overlay volume but become unregistered — wipe/recreate the
        # overlay volume when it accumulates orphans.
        microvm.writableStoreOverlay = "/nix/.rw-store";
        # Persist the guest Nix DB on the overlay volume. Without it
        # the DB (tmpfs rootfs) is forgotten at every VM reboot:
        # evaluator-materialised .drv files stay on the volume but
        # unregistered, and the queue runner aborts fresh builds as
        # "GC'ed" until the jobsetevals cache is manually reset.
        # nix-var-db-setup runs after local-fs (volume mounted) and
        # creates the source dir — tmpfiles would run before the
        # volume mount and be shadowed by it (same trap as the
        # Hydra PG dir in modules/nixos/hydra.nix).
        # Ordering: setup runs in the local-fs transaction right after
        # the overlay volume mount; the bind mount follows it there.
        # No `before = nix-daemon.socket` — that cycles against
        # sockets.target (socket -> basic.target -> setup -> socket)
        # and systemd breaks it by deleting jobs. The daemon only
        # starts on socket activation (first nix command, long after
        # local-fs), so the mount is in place by then regardless.
        systemd.services.nix-var-db-setup = {
          description = "Create persistent Nix DB directory on the writable store overlay volume";
          after = [ "local-fs.target" ];
          requires = [ "local-fs.target" ];
          wantedBy = [ "local-fs.target" ];
          serviceConfig.Type = "oneshot";
          serviceConfig.RemainAfterExit = true;
          # /dev/vdc = overlay volume (3rd volume in spec order).
          # Grows the fs after a host-side image truncate + VM
          # restart; no-op when already at device size.
          script = ''
            resize2fs /dev/vdc >/dev/null 2>&1 || true
            install -d -m 0755 /nix/.rw-store/var/nix/db
          '';
        };
        systemd.mounts = [
          {
            what = "/nix/.rw-store/var/nix/db";
            where = "/nix/var/nix/db";
            type = "none";
            options = "bind";
            after = [ "nix-var-db-setup.service" ];
            requires = [ "nix-var-db-setup.service" ];
          }
        ];
        # Uploaded build outputs accumulate on the overlay volume;
        # collect unreachable paths weekly so it cannot refill.
        nix.gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 14d";
        };
        imports = [
          (import ../../modules/nixos/woodpecker.nix)
          (import ../../modules/nixos/hydra.nix)
        ];
        lucy.services.woodpecker = {
          enable = true;
          dataDir = "/data/woodpecker";
          databaseName = "woodpecker";
          databaseUser = "woodpecker";
          databasePasswordSecret = "database/woodpecker";
          secretSecret = "devops/woodpecker-secret";
          # Public URL for GitHub OAuth callback + webhooks (TLS on the
          # gelbetasse VPS, proxied over Tailscale to mireo Caddy).
          host = "https://ci.gelbetasse.org";
          adminUser = "flakesonnix";
          agent.enable = true;
        };
        lucy.services.hydra = {
          enable = true;
          dataDir = "/data/hydra";
          databaseName = "hydra";
          databaseUser = "hydra";
          databasePasswordSecret = "database/hydra";
          # Builders (p53 services.hydra-builder) connect OUT to this
          # VM's queue runner via gRPC :50051 with the shared
          # devops/hydra-builder-token (staged in hydra.nix) — the old
          # SSH builderHost/publicKey config is ignored by the runner.
          adminUser = "lucy";
          # Declarative project over the hydra-src share: .jobsets derives
          # the "nixbsd-p53" flake jobset from hydra/jobsets.json in the
          # nixbsd-p53 repo (see ~/Documents/nixbsd-p53, mirrored to
          # mireo:~/hydra-src/nixbsd-p53).
          declarativeProject = {
            name = "nixbsd-p53";
            displayName = "NixBSD P53";
            description = "NixBSD setup for the ThinkPad P53 (dwl-scroll, console image) - declarative jobsets via hydra/jobsets.json in the repo";
            declFile = "hydra/jobsets.json";
            declType = "git";
            declValue = "file:///run/hydra-src/nixbsd-p53";
          };
        };
      };
    })
  ];

  # Host-side: strip overlay whiteouts from the writable-store
  # volume before each guest start. The guest's weekly nix-gc
  # deletes store paths from the merged view; deleting a lower
  # (virtiofs host-store) path leaves a whiteout in the upper
  # volume, which then hides the path from future boots
  # (2026-12-28: gc removed bash-interactive, the new system's
  # prepare-root shebang went ENOENT and the guest dropped to
  # emergency mode). Whiteouts are the mode-20000 char-device
  # entries in the upper /store. Removing them re-exposes the
  # immutable lower path; guest DB orphans are harmless here.
  systemd.services."microvm@devops".preStart = ''
    IMG=/var/lib/microvms/devops/hydra-nix-overlay.img
    if [ -f "$IMG" ]; then
      ${pkgs.e2fsprogs}/bin/debugfs -R "ls -l /store" "$IMG" 2>/dev/null \
        | awk '$2=="20000"{print $NF}' > /run/devops-whiteouts.txt || true
      { while read -r n; do echo "rm /store/$n"; done < /run/devops-whiteouts.txt; echo quit; } \
        | ${pkgs.e2fsprogs}/bin/debugfs -w "$IMG" >/dev/null 2>&1 || true
    fi
  '';
}
