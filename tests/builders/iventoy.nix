{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB;

  # ---- iventoy module unit tests (eval-time, no PXE hardware) ----
  iventoyEnabled = nixosEval [
    ../../modules/nixos/iventoy.nix
    { lucy.services.iventoy.enable = true; }
  ];
  iventoyDisabled = nixosEval [
    ../../modules/nixos/iventoy.nix
  ];
  iventoyFetchEnabled = nixosEval [
    ../../modules/nixos/iventoy.nix
    {
      lucy.services.iventoy.enable = true;
      lucy.services.iventoy.autoFetchIsos = true;
    }
  ];
  checkIventoy =
    forceB (
      iventoyDisabled.lucy.services.iventoy.enable == false
    ) "iventoy: must be disabled by default"
    && forceB (!(iventoyDisabled.systemd.services ? iventoy)) "iventoy: no service when disabled"
    && forceB (lib.hasInfix "iventoy-start" iventoyEnabled.systemd.services.iventoy.serviceConfig.ExecStart) "iventoy: start script falls back to WebUI-only without config.dat"
    && forceB (
      iventoyEnabled.systemd.services.iventoy.serviceConfig.Type == "forking"
      && iventoyEnabled.systemd.services.iventoy.serviceConfig.PIDFile == "/var/run/iventoy.pid"
    ) "iventoy: daemonizing upstream binary tracked via pidfile"
    && forceB iventoyEnabled.programs.nix-ld.enable "iventoy: nix-ld loader for pristine ELF"
    && forceB (
      lib.hasInfix "/lib/ld-linux-x86-64.so.2" (
        lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment
      )
      && !(lib.hasInfix "gcc-" (
        lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment
      ))
    ) "iventoy: NIX_LD points at the glibc loader (not gcc lib)"
    && forceB (lib.hasInfix "/lib/lin64" (lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment)) "iventoy: bundled libs found via lin64 in library path"
    && forceB (
      lib.elem pkgs.pcre2 iventoyEnabled.programs.nix-ld.libraries
      && lib.elem pkgs.libffi iventoyEnabled.programs.nix-ld.libraries
    ) "iventoy: bundled libglib deps via nix-ld"
    && forceB (
      !lib.elem 26000 iventoyEnabled.networking.firewall.interfaces.br0.allowedTCPPorts
      && lib.elem 16000 iventoyEnabled.networking.firewall.interfaces.br0.allowedTCPPorts
      && lib.elem 67 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
      && lib.elem 69 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
      && lib.elem 4011 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
    ) "iventoy: PXE ports on br0, WebUI loopback-only behind SSO gate"
    && forceB (
      !lib.elem 26000 iventoyEnabled.networking.firewall.allowedTCPPorts
      && !lib.elem 69 iventoyEnabled.networking.firewall.allowedUDPPorts
    ) "iventoy: no WAN exposure"
    && forceB (
      !(iventoyEnabled.systemd.timers ? iventoy-fetch-isos)
    ) "iventoy: no fetch timer by default"
    && forceB (
      iventoyFetchEnabled.systemd.timers.iventoy-fetch-isos.timerConfig.OnCalendar == "daily"
      && iventoyFetchEnabled.systemd.timers.iventoy-fetch-isos.timerConfig.Persistent == false
      && lib.hasInfix "curl" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "unzip" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "gnused" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "iventoy-fetch-isos.sh" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.serviceConfig.ExecStart
    ) "iventoy: daily ISO fetch timer when enabled";
in
{
  inherit
    iventoyEnabled
    iventoyDisabled
    iventoyFetchEnabled
    checkIventoy
    ;
}
