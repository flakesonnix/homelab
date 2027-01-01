# Shared skeleton for the nightly SSH cold-snapshot + restic backups
# (mail VM on mireo, Stalwart on the gelbetasse VPS). The per-host parts
# are the remote snapshot script (what to stop/copy on the target) and
# the post-transfer sanity checks; everything else — staging dir, ssh
# streaming, restic repo lifecycle, retention, optional off-host copy,
# hardened service + daily timer — is identical.
#
# Usage (from a host module):
#   (import ../../lib/mkSshBackup.nix { inherit pkgs lib; }) {
#     name = "mail-backup";
#     ...
#   }
# Returns { systemd.services.<name>; systemd.timers.<name>; } ready to
# use as (most of) a host module body.
{ pkgs, lib }:
{
  name,
  description,
  stateDir, # under /var/lib, e.g. "mail-backup"
  sshTarget, # e.g. "root@10.8.0.42"
  remoteScript, # bash run on the target; must stream a tar of the snapshot on stdout
  verifyScript, # bash run locally on $staging before restic (set -eu in effect)
  tag,
  keepDaily ? 7,
  keepWeekly ? 4,
  keepMonthly ? 6,
  check ? false, # `restic check` after backup
  copyTo ? null, # optional second repo (restic copy target, init on first run)
  passwordFile ? "/run/secrets/backup/stalwart",
}:
let
  inherit (lib)
    optionalString
    ;
  copyScript = optionalString (copyTo != null) ''
    # Off-host copy (different host/failure domain); init on first run.
    restic -r "${copyTo}" cat config >/dev/null 2>&1 || restic -r "${copyTo}" init
    restic copy --from-repo "$local_repo" --to-repo "${copyTo}"
    restic -r "${copyTo}" forget --tag ${tag} \
      --keep-daily ${toString keepDaily} --keep-weekly ${toString keepWeekly} \
      --keep-monthly ${toString keepMonthly} --prune
  '';
in
{
  systemd.services.${name} = {
    inherit description;
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = "lucy";
      StateDirectory = stateDir;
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
      state=/var/lib/${stateDir}
      staging=$(mktemp -d "$state/staging.XXXXXXXX")
      trap 'rm -rf "$staging"' EXIT

      # Remote cold snapshot, streamed as tar on stdout. The remote
      # EXIT trap restarts the service even if copying fails midway.
      ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes \
          -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
          ${sshTarget} bash -s <<'REMOTE' | tar -xp -C "$staging"
      ${remoteScript}
      REMOTE

      ${verifyScript}
      cat "$staging/meta/META.txt"

      export RESTIC_REPOSITORY="$state/repo"
      export RESTIC_PASSWORD_FILE=${passwordFile}
      export RESTIC_CACHE_DIR="$state/cache"
      local_repo="$state/repo"
      restic -r "$local_repo" cat config >/dev/null 2>&1 || restic -r "$local_repo" init
      restic -r "$local_repo" backup "$staging" --tag ${tag}
      ${optionalString check ''restic -r "$local_repo" check''}
      restic -r "$local_repo" forget --tag ${tag} \
        --keep-daily ${toString keepDaily} --keep-weekly ${toString keepWeekly} \
        --keep-monthly ${toString keepMonthly} --prune
      ${copyScript}
    '';
  };

  systemd.timers.${name} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "1h";
      Persistent = true;
    };
  };
}
