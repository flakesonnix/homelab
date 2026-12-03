{
  lib,
  pkgs,
  ...
}:
let
  keys = import ../../ssh-public-keys.nix { inherit lib; };
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "sshkeys";
      ip = (import ./vm-ips.nix).sshkeys;
      mem = 256;
      vcpu = 1;
      tcpPorts = [
        22
        80
      ];
      config =
        let
          keyDir = pkgs.runCommand "ssh-public-keys" { } ''
            mkdir -p $out
            cp ${../../keys}/*.pub $out/
            chmod 644 $out/*
          '';
        in
        {
          # Caddy-only homelab: no nginx in this VM either.
          services.caddy = {
            enable = true;
            virtualHosts."http://sshkeys.home.arpa" = {
              extraConfig = ''
                root * ${keyDir}
                file_server browse
              '';
            };
          };
        };
    })
  ];
}
