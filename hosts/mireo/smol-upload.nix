{ pkgs, ... }:
{
  # smol-upload: upload files from mireo into the smolkitten ZFS pool
  # (merrick-g) via a staging dir on smolkitten's local NVMe, avoiding
  # the NFS-sync commit latency (~10-20 MB/s) of writing over an NFS
  # mount of the pool. mireo itself mounts no pool (no /merrick-g, no
  # /data bind) — this ssh/rsync path is independent of any mount.
  # Script source: ./smol-upload.sh (kept
  # standalone-runnable; the shebang line is a comment to the wrapper
  # that writeShellScriptBin generates around it).
  environment.systemPackages = [
    pkgs.rsync
    pkgs.openssh
    (pkgs.writeShellScriptBin "smol-upload" (builtins.readFile ./smol-upload.sh))
  ];
}
