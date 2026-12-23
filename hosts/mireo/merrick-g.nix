# --- /merrick-g: ZFS pool on smolkitten via NFSv4 ---
# Pool `merrick-g` (mirror, 5.4T) lives on smolkitten (Fedora,
# smolkitten.home.arpa / 10.8.0.122), not on mireo. Export there
# (/etc/exports.d/mireo.exports, nfs-server enabled, firewalld rich
# rules accept tcp/2049 from mireo only):
#   /merrick-g 10.8.0.1(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=1000) fd00:cafe:1::1(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
# all_squash maps every mireo user to uid/gid 1000 on smolkitten
# (helianthus), so no NFSv4 idmapping is needed; new files land as
# helianthus in the pool, analogously to the bindfs view in
# /mnt/zfs/merrick-g on smolkitten (zfs-view-merrick-g.service).
# smolkitten keeps its SSSD lucy account (uid 20001) against the retained
# LLDAP directory (10.8.0.12, POSIX only); mireo lucy is a declarative
# local user. NFS here is all_squash anyway, so no uid mapping needed.
# NOTE: no fsid=0 in the export — with fsid=0 the export becomes the
# NFSv4 pseudo-root and mounting :/merrick-g fails with ENOENT.
# Stage 1: standalone mount at /merrick-g. Stage 2: /data (replacing
# the offline disk, hosts/mireo/optional-data.nix) binds only the
# dedicated /merrick-g/mireo-data subdir — deliberately NOT the whole
# pool: mireo's NFS re-export of /data (see
# data/hosts/mireo/settings.nix, all_squash to uid 1000) would
# otherwise LAN-expose the entire pool, including owner-only files
# such as fox.kdbx in the pool root. The guards in
# hosts/mireo/optional-data.nix (ConditionPathIsMountPoint=/data,
# mireo-data-setup tmpfiles) then initialize and gate the /data
# consumers (NFS re-export, Jellyfin virtiofs share) as before.
_: {
  fileSystems."/merrick-g" = {
    device = "smolkitten.home.arpa:/merrick-g";
    fsType = "nfs";
    options = [
      "nfsvers=4"
      "proto=tcp"
      "rw"
      "sync"
      "_netdev"
    ];
  };

  # Dedicated subdir of the pool (created on smolkitten via the bindfs
  # view, owned by helianthus there). Bind (not a second NFS mount) so
  # /data ordering, tmpfiles setup, and the optional-data guards keep
  # working off the single /merrick-g mount.
  fileSystems."/data" = {
    device = "/merrick-g/mireo-data";
    fsType = "none";
    options = [ "bind" ];
    depends = [ "/merrick-g" ];
  };
}
