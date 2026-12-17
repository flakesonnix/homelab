# Artifacts microVM: Attic binary cache.
# The retired registry disk is retained on the host, never deleted here.
{ ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "artifacts";
      ip = (import ./vm-ips.nix).attic;
      mem = 512; # RAM audit 3 (2026-12-16): guest used 226M, avail 480M of 707M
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
      tmpfiles = [
        "d /data/attic 0750 attic attic - -"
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
        # Add pci-setup script to satisfy ConditionPathExists in microvm-pci-devices@.service
        systemd.services."pci-setup-artifacts" = {
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/bin/true";
          };
        };
      };
    })
  ];
}
