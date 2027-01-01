{ pkgs, lib, ... }:
# Nightly restic backup of the mail VM (Stalwart, hosts/mireo/
# mail-microvm.nix) — the post-migration successor of stalwart-backup.nix
# (which pulls the still-live VPS store). Both run during transition;
# delete stalwart-backup.nix (import + tests) once the mail VM is
# verified live with autostart=true.
#
# Redundancy (three copies):
# 1. live: mail-data.img volume on the mail VM (mireo rootfs)
# 2. local: restic repo in this service's StateDirectory on mireo
#    rootfs (/var/lib/mail-backup/repo) — /data stays offline, so not
#    /data/backups (same deliberate choice as stalwart-backup.nix)
# 3. off-host: `restic copy` of every snapshot to an encrypted repo on
#    the gelbetasse VPS (sftp:root@gelbetasse.org:/var/lib/restic/
#    mail-repo) — survives mireo host/rootfs loss. The VPS is the mail
#    front host anyway; the repo is ciphertext there (restic password
#    is the existing sops backup/stalwart secret, owner lucy).
#
# Consistency: same cold-snapshot pattern as the VPS backup — inside
# the guest, stalwart is stopped, the data volume + TLS certs are
# copied + stalwart restarted (EXIT trap restarts it even on failure),
# and only then is the snapshot tarred/resticced here. A live RocksDB
# copy would not be consistent.
#
# Restore: `restic -r /var/lib/mail-backup/repo restore <id> --target
# /restore/path`, then copy var-lib-stalwart-mail/ into the guest
# volume at /var/lib/stalwart-mail/ and opt-stalwart-cert/ onto the
# cert volume at /opt/stalwart/cert/, chown stalwart-mail, start the
# guest. Drill this on a scratch VM before trusting it (see the
# migration checklist in mail-microvm.nix).
#
# Skeleton (staging/ssh/restic/timer): lib/mkSshBackup.nix.
(import ../../lib/mkSshBackup.nix { inherit pkgs lib; }) {
  name = "mail-backup";
  description = "Backup mail VM (Stalwart) via SSH cold snapshot + restic (local + gelbetasse copy)";
  stateDir = "mail-backup";
  sshTarget = "root@10.8.0.42";
  tag = "mail-vm";
  keepDaily = 14;
  check = true;
  copyTo = "sftp:root@gelbetasse.org:/var/lib/restic/mail-repo";

  # Remote cold snapshot in the guest, streamed as tar on stdout.
  # The EXIT trap restarts stalwart even if copying fails midway.
  # Fails loudly while the guest is unreachable — that is the point:
  # a silently skipped backup would pretend RPO 0.
  remoteScript = ''
    set -eu
    snap=$(mktemp -d /root/mail-backup-snapshot.XXXXXXXX)
    cleanup() {
      rc=$?
      trap - EXIT
      systemctl start stalwart 2>/dev/null || true
      rm -rf "$snap"
      exit "$rc"
    }
    trap cleanup EXIT
    systemctl stop stalwart
    mkdir -p "$snap/var-lib-stalwart-mail" "$snap/opt-stalwart-cert" "$snap/meta"
    cp -a /var/lib/stalwart-mail/. "$snap/var-lib-stalwart-mail/"
    cp -a /opt/stalwart/cert/. "$snap/opt-stalwart-cert/"
    { date -u +%FT%TZ; hostname; /run/current-system/sw/bin/stalwart --version; \
      systemctl cat stalwart; } > "$snap/meta/META.txt" 2>&1 || true
    systemctl start stalwart
    trap - EXIT
    tar -c -C "$snap" .
    rm -rf "$snap"
  '';

  # Post-transfer sanity: snapshot must contain the data volume + TLS.
  verifyScript = ''
    test -d "$staging/var-lib-stalwart-mail/data"
    test -s "$staging/opt-stalwart-cert/mail.gelbetasse.org.pem"
    test -s "$staging/meta/META.txt"
  '';
}
