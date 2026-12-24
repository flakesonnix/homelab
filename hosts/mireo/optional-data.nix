{
  config,
  lib,
  pkgs,
  ...
}:
let
  systemd = config.systemd.package;
  dataVMs = lib.attrNames (
    lib.filterAttrs (
      _: vm:
      lib.any (share: share.source == "/data" || lib.hasPrefix "/data/" share.source) (
        vm.config.config.microvm.shares or [ ]
      )
    ) (config.microvm.vms or { })
  );
  consumers = [
    "nfs-server"
    "nfs-mountd"
  ]
  # Host Jellyfin reads its library from /data/Jellyfin (was the retired
  # guest's virtiofs share): same mount guard, no writable check (reader).
  ++ lib.optional (config.services.jellyfin.enable or false) "jellyfin"
  ++ lib.concatMap (name: [
    "microvm@${name}"
    "microvm-virtiofsd@${name}"
  ]) dataVMs;
  mountGuard = {
    after = [ "data.mount" ];
    unitConfig = {
      # Hard mount dependencies fail before conditions can skip a missing disk.
      StopPropagatedFrom = [ "data.mount" ];
      ConditionPathIsMountPoint = "/data";
    };
  };
  writableData = pkgs.writeShellScript "mireo-data-writable" ''
    # ext4 can retain the VFS "rw" flag after aborting its journal. Check
    # emergency_ro too; never probe a broken filesystem by writing to it.
    options=$(${pkgs.util-linux}/bin/findmnt --noheadings --raw --mountpoint /data --output OPTIONS) || exit 1
    if [[ ",$options," == *,ro,* || ",$options," == *,emergency_ro,* ]]; then
      echo "/data is read-only or has an aborted journal; skipping storage writes" >&2
      exit 1
    fi
  '';
in
{
  # TEMP 2026-11-28: /data disk offline; mount removed so deploy can activate.
  # Everything below stays in place — each consumer is gated on
  # ConditionPathIsMountPoint=/data, so it is skipped while the disk is gone.
  # Re-add the fileSystem here and in data/hosts/mireo/settings.nix when the
  # disk is restored.

  systemd.services = {
    # Exclude all /data rules, including structured rules from microvm.nix.
    systemd-tmpfiles-setup.serviceConfig.ExecStart = lib.mkForce [
      ""
      "${systemd}/bin/systemd-tmpfiles --create --remove --boot --exclude-prefix=/dev --exclude-prefix=/data"
    ];
    systemd-tmpfiles-resetup.serviceConfig.ExecStart = lib.mkForce "${systemd}/bin/systemd-tmpfiles --create --remove --exclude-prefix=/dev --exclude-prefix=/data";

    mireo-data-setup = mountGuard // {
      description = "Initialize mireo data directories only on the mounted filesystem";
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ config.environment.etc."tmpfiles.d".source ];
      # Each consumer can request this skipped oneshot again while /data is
      # read-only. Those harmless checks must not exhaust the start limit.
      unitConfig = mountGuard.unitConfig // {
        StartLimitIntervalSec = 0;
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecCondition = writableData;
        ExecStart = "${systemd}/bin/systemd-tmpfiles --create --remove --prefix=/data";
      };
    };
  }
  // lib.genAttrs consumers (
    name:
    mountGuard
    // {
      requires = [ "mireo-data-setup.service" ];
      after = mountGuard.after ++ [ "mireo-data-setup.service" ];
    }
    //
      lib.optionalAttrs
        (builtins.elem name [
          "nfs-server"
          "nfs-mountd"
        ])
        {
          serviceConfig.ExecCondition = writableData;
        }
  );
}
