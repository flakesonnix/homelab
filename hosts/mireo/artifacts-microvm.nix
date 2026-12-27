# Artifacts microVM: Attic binary cache.
# The retired registry disk is retained on the host, never deleted here.
{ ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "artifacts";
      ip = (import ./vm-ips.nix).attic;
      mem = 384; # RAM audit 4 (2026-12-23): guest used 108M (226M peak at audit 3) of 456M
      vcpu = 2;
      tcpPorts = [
        22
        80
      ];
      volumes = [
        {
          image = "attic-data.img";
          mountPoint = "/data/attic";
          size = 4096;
          user = "attic";
          group = "attic";
        }
      ];
      shares = [
        {
          tag = "artifacts-secrets";
          source = "/run/secrets/artifacts";
          mountPoint = "/run/secrets/artifacts";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          (import ../../modules/nixos/attic.nix)
          ./attic-cache.nix
          (import ./ldap-web-guard.nix [ 80 ])
        ];
        lucy.services.attic = {
          enable = true;
          dataDir = "/data/attic";
        };
      };
    })
  ];
}
