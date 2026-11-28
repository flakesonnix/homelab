# Dashboard microVM (br0, behind Caddy on mireo).
# Homepage (gethomepage.dev): declarative tiles/widgets as YAML in the store.
# Reachable at http://dash.home.arpa and http://start.home.arpa.
{ lib, ... }:
let
  # Same reserved-address source as dnsmasq and the NetBox/LibreNMS sync,
  # so the "LAN addresses" tiles always match the current DNS/IP plan.
  lanAddresses = (import ../../data/network/devices.nix { inherit lib; }).addresses;
  lanTiles = lib.mapAttrsToList (_: addr: {
    "${addr.dns_name}" = {
      href = "http://${addr.dns_name}";
      description = "${addr.ip} / fd00:cafe:1::${lib.last (lib.splitString "." addr.ip)}";
    };
  }) lanAddresses;
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "dash";
      ip = (import ./vm-ips.nix).dash;
      mem = 1024;
      vcpu = 1;
      tcpPorts = [
        22
        8082
      ];
      volumes = [
        {
          image = "dash-data.img";
          mountPoint = "/var/lib/homepage-dashboard";
          size = 512;
          user = "dash";
          group = "dash";
        }
      ];
      config = {
        users.users.dash = {
          isSystemUser = true;
          group = "dash";
        };
        users.groups.dash = { };
        # Upstream uses DynamicUser + StateDirectory, which conflicts with
        # the mounted volume (exit 238, same trap as uptime-kuma/lldap).
        # Use a static user like in lldap-microvm.nix.
        systemd.services.homepage-dashboard.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "dash";
          Group = "dash";
        };
        services.homepage-dashboard = {
          enable = true;
          listenPort = 8082;
          allowedHosts = "localhost:8082,127.0.0.1:8082,dash.home.arpa,start.home.arpa,10.8.0.32:8082";
          settings = {
            title = "Homelab";
            description = "Homelab startpage";
            theme = "dark";
            color = "slate";
          };
          widgets = [
            {
              resources = {
                cpu = true;
                memory = true;
                disk = "/";
              };
            }
            {
              search = {
                provider = "duckduckgo";
                target = "_blank";
              };
            }
          ];
          services = [
            {
              Media = [
                {
                  Jellyfin = {
                    icon = "jellyfin";
                    href = "http://jellyfin.home.arpa";
                    description = "Movies and series";
                  };
                }
                {
                  Music = {
                    icon = "musicbrainz";
                    href = "http://music.home.arpa";
                    description = "MPD + Behringer mixer";
                  };
                }
                {
                  Immich = {
                    icon = "immich";
                    href = "https://10.8.0.21";
                    description = "Photos";
                  };
                }
              ];
            }
            {
              Monitoring = [
                {
                  Grafana = {
                    icon = "grafana";
                    href = "http://grafana.home.arpa";
                    description = "Metrics and dashboards";
                  };
                }
                {
                  Prometheus = {
                    icon = "prometheus";
                    href = "http://prometheus.home.arpa";
                    description = "Metrics backend";
                  };
                }
                {
                  Uptime-Kuma = {
                    icon = "uptime-kuma";
                    href = "http://uptime-kuma.home.arpa";
                    description = "Status and monitors";
                  };
                }
                {
                  Status = {
                    icon = "uptime-kuma";
                    href = "http://status.home.arpa";
                    description = "Public status page";
                  };
                }
              ];
            }
            {
              Network = [
                {
                  NetBox = {
                    icon = "netbox";
                    href = "http://netbox.home.arpa";
                    description = "IPAM / DCIM inventory";
                  };
                }
                {
                  LibreNMS = {
                    icon = "librenms";
                    href = "http://librenms.home.arpa";
                    description = "Network monitoring";
                  };
                }
                {
                  AdGuard = {
                    icon = "adguard-home";
                    href = "http://adguard.home.arpa";
                    description = "DNS filtering";
                  };
                }
              ];
            }
            {
              Identity = [
                {
                  LLDAP = {
                    icon = "lldap";
                    href = "http://lldap.home.arpa";
                    description = "LDAP directory";
                  };
                }
                {
                  Pocket-ID = {
                    icon = "keycloak";
                    href = "http://pocket-id.home.arpa";
                    description = "SSO login";
                  };
                }
              ];
            }
            {
              Apps = [
                {
                  Nextcloud = {
                    icon = "nextcloud";
                    href = "https://10.8.0.14";
                    description = "Files";
                  };
                }
                {
                  Paperless = {
                    icon = "paperless-ngx";
                    href = "http://10.8.0.22";
                    description = "Documents";
                  };
                }
                {
                  ntfy = {
                    icon = "ntfy";
                    href = "http://ntfy.home.arpa";
                    description = "Push notifications";
                  };
                }
                {
                  Syncthing = {
                    icon = "syncthing";
                    href = "http://10.8.0.26:8384";
                    description = "File sync";
                  };
                }
                {
                  Woodpecker = {
                    icon = "woodpecker-ci";
                    href = "http://10.8.0.17";
                    description = "CI";
                  };
                }
                {
                  Yammat = {
                    icon = "calendar";
                    href = "http://yammat.home.arpa";
                    description = "Events";
                  };
                }
              ];
            }
            {
              System = [
                {
                  CUPS = {
                    icon = "printer";
                    href = "http://cups.home.arpa";
                    description = "Printing";
                  };
                }
                {
                  SSH-Keys = {
                    icon = "key";
                    href = "http://sshkeys.home.arpa";
                    description = "Public keys";
                  };
                }
              ];
            }
            {
              # One tile per reserved LAN address; the description carries
              # both the IPv4 and the matching static ULA from vm-ips.nix.
              "LAN addresses" = lanTiles;
            }
          ];
          bookmarks = [
            {
              Homelab = [
                {
                  db210-org = [
                    {
                      abbr = "db";
                      href = "https://db210.org/";
                    }
                  ];
                }
              ];
            }
          ];
        };
      };
    })
  ];
}
