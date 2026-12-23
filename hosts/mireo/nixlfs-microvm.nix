# NixLFS build microVM: builds NixLFS (LFS 12.4 + OpenRC) on a single
# vCPU in the background; the build log is readable on the host via the
# read-write virtiofs share at /var/lib/microvms/nixlfs/logs/build.log
# (mireo).
#
# The guest store must be writable, but microvm-base mounts the host
# store read-only at /nix/.ro-store (exposed as /nix/store). A boot-time
# overlay (lower = ro-store, upper/work on the data volume) makes
# /nix/store writable without copying the host store into the guest;
# /nix/var is bind-mounted from the volume so the nix DB persists
# across guest reboots (rootfs is ephemeral).
{ pkgs, ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "nixlfs";
      ip = (import ./vm-ips.nix).nixlfs;
      # 8G (was 4G): ssglibc `make check` OOM-killed at 4G — the test
      # process alone took 3.3G anon + 2G shmem (2026-12-23, 30-min
      # retry cycles). 1 vCPU stays the hard limit regardless.
      mem = 8192;
      vcpu = 1; # hard requirement: 1-Core-Gast, kein Core-Klau auf mireo
      tcpPorts = [ 22 ];
      volumes = [
        {
          image = "nixlfs-data.img";
          mountPoint = "/data/nixlfs";
          size = 81920; # ~80G: NixLFS-Buildartefakte + Store-Upper >> 25G
        }
      ];
      shares = [
        {
          tag = "nixlfs-logs";
          source = "/var/lib/microvms/nixlfs/logs";
          mountPoint = "/data/nixlfs/log";
          readOnly = false;
        }
      ];
      tmpfiles = [
        "d /data/nixlfs 0755 root root - -"
      ];
      config = {
        nix.enable = true;
        nix.settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          sandbox = true; # NixOS-Default; explizit, damit es so bleibt
          max-jobs = 1; # 1-vCPU-Gast: nie parallele Builds queuen
          cores = 1;
        };
        environment.systemPackages = with pkgs; [
          git
          curl
        ];
        systemd.services = {
          "nixlfs-store-overlay" = {
            description = "Writable /nix/store via overlay on the data volume (before nix-daemon)";
            wantedBy = [ "multi-user.target" ];
            before = [ "nix-daemon.service" ];
            requiredBy = [ "nix-daemon.service" ];
            unitConfig.RequiresMountsFor = "/data/nixlfs";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${pkgs.writeShellScript "nixlfs-store-overlay" ''
                set -eu
                base=/data/nixlfs
                install -d -o root -g nixbld -m 1775 "$base/store-upper"
                install -d -o root -g root -m 0755 "$base/store-work" "$base/var"
                mkdir -p /nix/var
                if ! awk '$2 == "/nix/store" && $3 == "overlay" { f = 1 } END { exit !f }' /proc/mounts; then
                  ${pkgs.util-linux}/bin/mount -t overlay overlay \
                    -o lowerdir=/nix/.ro-store,upperdir="$base/store-upper",workdir="$base/store-work" \
                    /nix/store
                fi
                if ! awk '$2 == "/nix/var" { f = 1 } END { exit !f }' /proc/mounts; then
                  ${pkgs.util-linux}/bin/mount --bind "$base/var" /nix/var
                fi
              ''}";
            };
          };
          "nixlfs-build" = {
            description = "Build NixLFS (LFS 12.4 + OpenRC) in the background";
            wantedBy = [ "multi-user.target" ];
            after = [
              "network-online.target"
              "nix-daemon.service"
              "nixlfs-store-overlay.service"
            ];
            wants = [ "network-online.target" ];
            unitConfig = {
              RequiresMountsFor = "/data/nixlfs";
              # First boot must not auto-clone: the ported tree is rsynced
              # in manually after the overlay smoke test; only then start.
              ConditionPathExists = "/data/nixlfs/src/NixLFS/.git";
              # Bounded retries: a deterministic build failure must not
              # loop forever (2026-12-19..22: 7657 restarts in 3 days on
              # the diffutils cross-configure error). After 5 starts
              # within 10 minutes the unit stays failed until manual reset.
              StartLimitIntervalSec = "10min";
              StartLimitBurst = 5;
            };
            serviceConfig = {
              Type = "simple";
              Restart = "on-failure";
              RestartSec = 15;
              Environment = [
                "HOME=/root"
                "PATH=/run/current-system/sw/bin:/usr/bin:/bin"
              ];
              ExecStart = "${pkgs.writeShellScript "nixlfs-build" ''
                set -o pipefail
                export HOME=/root
                src=/data/nixlfs/src/NixLFS
                git config --global --add safe.directory "$src" 2>/dev/null || true
                mkdir -p "$(dirname "$src")" /data/nixlfs/log
                # Clone once; afterwards the checkout is managed manually
                # (ssh/rsync) - no auto-pull on restart.
                if [ ! -d "$src/.git" ]; then
                  rm -rf "$src"
                  git clone https://github.com/flakesonnix/NixLFS.git "$src" || exit 1
                  git -C "$src" checkout openrc || exit 1
                fi
                ts=$(date +%Y%m%d-%H%M%S)
                log="/data/nixlfs/log/build-$ts.log"
                ln -sfn "$(basename "$log")" /data/nixlfs/log/build.log
                {
                  echo "=== nixlfs-build started $(date -Is) ==="
                  echo "branch: $(git -C "$src" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")"
                  echo "commit: $(git -C "$src" rev-parse HEAD 2>/dev/null || echo "?")"
                } >> "$log"
                cd "$src" || exit 1
                nix build --print-out-paths -L .#default 2>&1 | tee -a "$log"
              ''}";
            };
          };
        };
      };
    })
  ];

  # Host side: directory behind the read-write virtiofs log share.
  # NOTE: ssh-host-keys provisioning
  # (/var/lib/microvms/nixlfs/ssh-host-keys/) is deliberately NOT done
  # here - it happens once at deploy time (see report), like gaming's
  # gaming-host-keys unit but manually by the deployer.
  systemd.tmpfiles.rules = [
    "d /var/lib/microvms/nixlfs/logs 0750 root root - -"
  ];
}
