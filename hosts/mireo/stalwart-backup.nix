{ pkgs, ... }: {
  # Pull-based backup of the Stalwart mail server on the gelbetasse VPS
  # (mail account for gelbetasse.org; NOT managed by this repo — the VPS
  # runs a hand-installed stalwart.service, config in
  # /etc/stalwart/config.json, RocksDB store in /var/lib/stalwart/data).
  #
  # A live copy of the RocksDB directory is not a consistent snapshot, so
  # the remote script stops stalwart briefly, copies the store+config to
  # a snapshot dir on the VPS, restarts it (also via the EXIT trap on any
  # failure), and only then streams the snapshot here over SSH. Mail
  # downtime is the local copy time (seconds for the current ~450M store);
  # the tar/transfer/restic work afterwards happens with stalwart back up.
  #
  # The snapshot also carries /etc/stalwart/stalwart.env (main file only,
  # no .bak/.before-* leftovers), the TLS certs in /opt/stalwart/cert and
  # the systemd unit (+drop-ins) — everything a restore on a fresh VPS
  # needs besides the stalwart binary itself.
  #
  # Repository: restic (encrypted, password via sops) in the service's
  # StateDirectory /var/lib/stalwart-backup/repo on mireo's rootfs.
  # /data is offline since 2026-11 (see optional-data.nix), so the repo
  # deliberately does NOT live under /data/backups; move the directory
  # and point RESTIC_REPOSITORY there once /data returns.
  # Restore: `restic -r /var/lib/stalwart-backup/repo restore <id>
  # --target /restore/path`, then put etc-stalwart/, var-lib-stalwart/
  # (→ /var/lib/stalwart/data), opt-stalwart-cert/ and systemd-stalwart/
  # back on the VPS and `systemctl start stalwart`.
  systemd.services.stalwart-backup = {
    description = "Backup Stalwart (gelbetasse.org VPS) via SSH snapshot + restic";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = "lucy";
      StateDirectory = "stalwart-backup";
      StateDirectoryMode = "0700";
      UMask = "0077";
      PrivateTmp = true;
      ProtectSystem = "strict";
      NoNewPrivileges = true;
    };
    path = [
      pkgs.coreutils
      pkgs.gnutar
      pkgs.openssh
      pkgs.restic
    ];
    script = ''
      set -eu -o pipefail
      state=/var/lib/stalwart-backup
      staging=$(mktemp -d "$state/staging.XXXXXXXX")
      trap 'rm -rf "$staging"' EXIT

      # Remote cold snapshot on gelbetasse, streamed as tar on stdout.
      # The EXIT trap restarts stalwart even if copying fails midway.
      ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes \
          -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
          root@gelbetasse.org bash -s <<'REMOTE' | tar -xp -C "$staging"
      set -eu
      snap=$(mktemp -d /root/stalwart-backup-snapshot.XXXXXXXX)
      cleanup() {
        rc=$?
        trap - EXIT
        systemctl start stalwart 2>/dev/null || true
        rm -rf "$snap"
        exit "$rc"
      }
      trap cleanup EXIT
      systemctl stop stalwart
      mkdir -p "$snap/etc-stalwart" "$snap/var-lib-stalwart" \
               "$snap/opt-stalwart-cert" "$snap/systemd-stalwart" "$snap/meta"
      cp -a /etc/stalwart/config.json /etc/stalwart/stalwart.env "$snap/etc-stalwart/"
      cp -a /var/lib/stalwart/. "$snap/var-lib-stalwart/"
      cp -a /opt/stalwart/cert/. "$snap/opt-stalwart-cert/"
      cp -a /etc/systemd/system/stalwart.service "$snap/systemd-stalwart/"
      cp -a /etc/systemd/system/stalwart.service.d "$snap/systemd-stalwart/" 2>/dev/null || true
      { date -u +%FT%TZ; hostname; /usr/local/bin/stalwart --version; } \
        > "$snap/meta/META.txt" 2>&1 || true
      systemctl start stalwart
      trap - EXIT
      tar -c -C "$snap" .
      rm -rf "$snap"
      REMOTE

      test -s "$staging/etc-stalwart/config.json"
      test -s "$staging/etc-stalwart/stalwart.env"
      test -d "$staging/var-lib-stalwart/data"
      test -s "$staging/meta/META.txt"
      cat "$staging/meta/META.txt"

      export RESTIC_REPOSITORY="$state/repo"
      export RESTIC_PASSWORD_FILE=/run/secrets/backup/stalwart
      export RESTIC_CACHE_DIR="$state/cache"
      restic cat config >/dev/null 2>&1 || restic init
      restic backup "$staging" \
        --tag stalwart-gelbetasse
      restic forget --tag stalwart-gelbetasse \
        --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
    '';
  };

  systemd.timers.stalwart-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "1h";
      Persistent = true;
    };
  };
}
