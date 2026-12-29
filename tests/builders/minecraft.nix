{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB;

  # ---- minecraft module unit tests (eval-time, no game) ----
  minecraftEnabled = nixosEval [
    ../../modules/nixos/minecraft.nix
    { lucy.services.minecraft.enable = true; }
  ];
  minecraftDisabled = nixosEval [
    ../../modules/nixos/minecraft.nix
  ];
  checkMinecraft =
    forceB (
      minecraftDisabled.lucy.services.minecraft.enable == false
    ) "minecraft: must be disabled by default"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.wantedBy == [ "multi-user.target" ]
    ) "minecraft: service wanted by multi-user"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.User == "lucy"
    ) "minecraft: service runs as lucy"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.WorkingDirectory == "/home/lucy/mcserver"
    ) "minecraft: runs in ~/mcserver"
    && forceB (lib.hasInfix "nogui" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: headless flag present"
    && forceB (lib.hasInfix "server.jar" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: starts server.jar"
    && forceB (lib.hasInfix "temurin-jre-bin-25" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: Java 25 for Paper 26.x"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.Restart == "on-failure"
    ) "minecraft: restarts only on crash"
    && forceB (lib.hasInfix "minecraft.service" minecraftEnabled.security.polkit.extraConfig) "minecraft: lucy polkit rule present"
    && forceB (!(minecraftDisabled.systemd.services ? minecraft)) "minecraft: no service when disabled";
in
{
  inherit minecraftEnabled minecraftDisabled checkMinecraft;
}
