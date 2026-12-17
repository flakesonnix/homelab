{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  podman = cfg.virtualisation.podman;
  user = cfg.users.users.lucy;
in
assert lib.assertMsg (
  podman.enable
  && cfg.virtualisation.containers.enable
  && lib.elem podman.package cfg.environment.systemPackages
) "p53 must install Podman with its NixOS container integration";
assert lib.assertMsg (
  user.isNormalUser
  && (
    user.autoSubUidGidRange
    || (
      lib.any (range: range.count >= 65536) user.subUidRanges
      && lib.any (range: range.count >= 65536) user.subGidRanges
    )
  )
  && cfg.security.wrappers.newuidmap.enable
  && cfg.security.wrappers.newgidmap.enable
) "lucy must have subordinate UID/GID ranges and helpers for rootless Podman";
assert lib.assertMsg (
  podman.defaultNetwork.settings.dns_enabled
  && !podman.dockerCompat
  && !podman.dockerSocket.enable
  && !cfg.virtualisation.docker.enable
  && !self.nixosConfigurations.mireo.config.virtualisation.podman.enable
) "Podman must provide container DNS on p53 without replacing Docker or changing mireo";
pkgs.runCommand "podman-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
  export HOME="$TMPDIR/home"
  mkdir -p "$HOME"
  ${lib.getExe podman.package} --version
  jq --exit-status '.dns_enabled == true and .name == "podman"' \
    ${cfg.environment.etc."containers/networks/podman.json".source} >/dev/null
  touch "$out"
''
