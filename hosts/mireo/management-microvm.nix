# Management microVM: NetBox (IPAM/DCIM) + LibreNMS (monitoring)
# Each app serves its own nginx vhost inside the VM; mireo's Caddy proxies
# http://netbox.home.arpa and http://librenms.home.arpa to port 80.
# Postgres/Redis/MySQL live locally in this VM — no dependency on the still
# deactivated dedicated postgres VM. API tokens for the reconcile units come
# from host sops (management/*) through the read-only virtiofs share.
{ pkgs, ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "management";
      # NetBox and LibreNMS share one VM / one address; .16 stays reserved.
      ip = (import ./vm-ips.nix).netbox;
      # Never exactly 2048 MB (QEMU hangs, microvm.nix#171).
      mem = 2304;
      vcpu = 2;
      tcpPorts = [
        22
        80
      ];
      volumes = [
        {
          image = "netbox-data.img";
          mountPoint = "/var/lib/netbox";
          size = 2048;
          user = "netbox";
          group = "netbox";
        }
        {
          image = "librenms-data.img";
          mountPoint = "/var/lib/librenms";
          size = 2048;
          user = "librenms";
          group = "librenms";
        }
      ];
      shares = [
        {
          tag = "management-secrets";
          source = "/run/secrets/management";
          mountPoint = "/run/secrets/management";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          # Only the Nix -> app reconcile units; the apps themselves are
          # provided by nixpkgs' services.netbox / services.librenms below.
          (import ../../modules/nixos/netbox.nix)
          (import ../../modules/nixos/librenms.nix)
        ];

        lucy.services.netbox = {
          enable = true;
          dataDir = "/var/lib/netbox";
        };
        lucy.services.librenms = {
          enable = true;
          dataDir = "/var/lib/librenms";
        };

        # LibreNMS' NixOS module asserts a configured time zone.
        time.timeZone = "Europe/Berlin";

        services.netbox = {
          enable = true;
          # The module's stateVersion-based default selects netbox_4_5, which
          # was removed from this nixpkgs (throws). Pin the maintained release.
          package = pkgs.netbox;
          settings.ALLOWED_HOSTS = [
            "netbox.home.arpa"
            "10.8.0.15"
          ];
          nginx = {
            enable = true;
            hostname = "netbox.home.arpa";
          };
        };

        services.librenms = {
          enable = true;
          hostname = "librenms.home.arpa";
          # Local MariaDB with unix-socket auth: no DB password secret needed.
          database = {
            createLocally = true;
            socket = "/run/mysqld/mysqld.sock";
          };
          nginx.serverAliases = [ "10.8.0.15" ];
        };

        # Satisfy ConditionPathExists in microvm-pci-devices@.service.
        systemd.services."pci-setup-management" = {
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/bin/true";
          };
        };
      };
    })
  ];
}
