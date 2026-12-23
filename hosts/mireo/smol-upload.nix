{ pkgs, ... }:
{
  # smol-upload: upload files from mireo into the smolkitten ZFS pool
  # (merrick-g) via a staging dir on smolkitten's local NVMe, avoiding
  # the NFS-sync commit latency (~10-20 MB/s) of a direct copy to the
  # /merrick-g|/data mounts. Script source: ./smol-upload.sh (kept
  # standalone-runnable; the shebang line is a comment to the wrapper
  # that writeShellScriptBin generates around it).
  environment.systemPackages = [
    pkgs.rsync
    pkgs.openssh
    (pkgs.writeShellScriptBin "smol-upload" (builtins.readFile ./smol-upload.sh))
  ];
}
