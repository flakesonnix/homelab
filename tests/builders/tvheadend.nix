{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB;

  # ---- tvheadend unit tests (loopback + --noacl behind ldap-guard) ----
  tvhEnabled = nixosEval [
    ../../modules/nixos/tvheadend.nix
    {
      lucy.services.tvheadend.enable = true;
    }
  ];
  tvhDisabled = nixosEval [
    ../../modules/nixos/tvheadend.nix
    {
      lucy.services.tvheadend.enable = false;
    }
  ];
  unit = tvhEnabled.systemd.services.tvheadend;
  checkTvheadend =
    forceB (unit.serviceConfig.User == "tvheadend") "tvheadend: runs as dedicated system user"
    && forceB (lib.hasInfix "--bindaddr 127.0.0.1" unit.serviceConfig.ExecStart) "tvheadend: loopback-only bind (ldap-guard is the only door)"
    && forceB (lib.hasInfix "--noacl" unit.serviceConfig.ExecStart) "tvheadend: internal ACL off (LDAP auth lives in Caddy)"
    && forceB (lib.hasInfix "-c /var/lib/tvheadend" unit.serviceConfig.ExecStart) "tvheadend: state under /var/lib/tvheadend"
    && forceB (
      lib.hasInfix "--http_port 9981" unit.serviceConfig.ExecStart
      && lib.hasInfix "--htsp_port 9982" unit.serviceConfig.ExecStart
    ) "tvheadend: default HTTP/HTSP ports"
    && forceB (lib.elem "SIGABRT" unit.serviceConfig.SuccessExitStatus) "tvheadend: upstream shutdown abort counts as clean stop"
    && forceB (
      !(tvhDisabled ? systemd && tvhDisabled.systemd.services ? tvheadend)
      || tvhDisabled.systemd.services.tvheadend.wantedBy == [ ]
    ) "tvheadend: no unit wanted when disabled"
    && forceB (
      tvhEnabled.lucy.services.tvheadend.package ? pname
      && tvhEnabled.lucy.services.tvheadend.package.pname == "tvheadend"
    ) "tvheadend: vendored package is the default";
in
{
  inherit tvhEnabled checkTvheadend;
}
