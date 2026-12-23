# Dashboard microVM (br0, behind Caddy on mireo).
# Homepage (gethomepage.dev): declarative tiles/widgets as YAML in the store.
# Reachable at https://dash.home.arpa and https://start.home.arpa (LDAP).
{ config, lib, ... }:
let
  matrix = config.microvm.vms.communication.config.config.services.matrix-synapse;
  mumble = config.services.murmur;
  # Same reserved-address source as dnsmasq,
  # so the "LAN addresses" tiles always match the current DNS/IP plan.
  lanAddresses = (import ../../data/network/devices.nix { inherit lib; }).addresses;
  web = import ../../data/network/ldap-web.nix;
  lanWebLinks =
    lib.genAttrs (lib.attrNames (web.gateway // web.native)) (host: "https://${host}/")
    // {
      "cups.home.arpa" = "http://cups.home.arpa/";
      "sshkeys.home.arpa" = "http://sshkeys.home.arpa/";
      "ntfy.home.arpa" = "http://ntfy.home.arpa/";
      "attic.home.arpa" = "https://attic.home.arpa/";
    };
  # Reservations without a WebUI are inventory, not guessed HTTP links.
  # Keep the retired Pocket ID reservation in DNS, but not on the dashboard.
  lanTiles = lib.mapAttrsToList (_: addr: {
    "${addr.dns_name}" = {
      description = "${addr.ip} / fd00:cafe:1::${lib.last (lib.splitString "." addr.ip)}";
    }
    // lib.optionalAttrs (builtins.hasAttr addr.dns_name lanWebLinks) {
      href = lanWebLinks.${addr.dns_name};
    };
  }) (builtins.removeAttrs lanAddresses [ "pocket-id" ]);
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "dash";
      ip = (import ./vm-ips.nix).dash;
      mem = 512; # RAM audit 3 (2026-12-16): guest used 338M, avail 369M of 708M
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
        imports = [ (import ./ldap-web-guard.nix [ 8082 ]) ];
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
            description = "Services, downloads and LAN inventory";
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
                    href = "https://jellyfin.home.arpa/";
                    description = "Movies and series (requires /data)";
                  };
                }
                {
                  Music = {
                    icon = "musicbrainz";
                    href = "https://music.home.arpa/";
                    description = "MPD + Behringer mixer (requires /data)";
                  };
                }
              ];
            }
            {
              Documents = [
                {
                  Wiki = {
                    icon = "mdi-book-open-page-variant-outline";
                    href = "https://wiki.home.arpa/";
                    description = "Homelab documentation · LDAP login";
                  };
                }
                {
                  Paperless = {
                    icon = "paperless-ngx";
                    href = "https://paperless.home.arpa/";
                    description = "Documents · German/English OCR · LDAP login";
                  };
                }
              ];
            }
            {
              Downloads = [
                {
                  Sonarr = {
                    icon = "sonarr";
                    href = "https://sonarr.home.arpa/";
                    description = "Series · Mullvad VPN";
                  };
                }
                {
                  Radarr = {
                    icon = "radarr";
                    href = "https://radarr.home.arpa/";
                    description = "Movies · Mullvad VPN";
                  };
                }
                {
                  Prowlarr = {
                    icon = "prowlarr";
                    href = "https://prowlarr.home.arpa/";
                    description = "Indexers · Mullvad VPN";
                  };
                }
                {
                  Bazarr = {
                    icon = "bazarr";
                    href = "https://bazarr.home.arpa/";
                    description = "Subtitles · Mullvad VPN";
                  };
                }
                {
                  qBittorrent = {
                    icon = "qbittorrent";
                    href = "https://qbittorrent.home.arpa/";
                    description = "qui web UI · Mullvad VPN";
                  };
                }
              ];
            }
            {
              KI = [
                {
                  nanobot = {
                    icon = "mdi-robot-outline";
                    href = "http://nanobot.home.arpa:8765/";
                    description = "Agent WebUI (Token) · Host-Ollama GTX 1070";
                  };
                }
                {
                  OpenClaw = {
                    icon = "mdi-shield-half-full";
                    href = "http://openclaw.home.arpa:18789/";
                    description = "Agent Gateway (Token) · Host-Ollama GTX 1070";
                  };
                }
                {
                  Ollama = {
                    icon = "mdi-brain";
                    href = "http://mireo.home.arpa:11434/";
                    description = "Model API qwen2.5-coder:7b (LAN only)";
                  };
                }
              ];
            }
            {
              Monitoring = [
                {
                  Grafana = {
                    icon = "grafana";
                    href = "https://grafana.home.arpa/";
                    description = "Metrics and dashboards";
                  };
                }
                {
                  Prometheus = {
                    icon = "prometheus";
                    href = "https://prometheus.home.arpa/";
                    description = "Metrics backend";
                  };
                }
                {
                  Uptime-Kuma = {
                    icon = "uptime-kuma";
                    href = "https://uptime-kuma.home.arpa/";
                    description = "Status and monitors";
                  };
                }
                {
                  Status = {
                    icon = "uptime-kuma";
                    href = "https://uptime-kuma.home.arpa/status/homelab";
                    description = "Public status page";
                  };
                }
              ];
            }
            {
              Network = [
                {
                  "LAN-VPN" = {
                    icon = "mdi-vpn";
                    href = "https://vpn.home.arpa/";
                    description = "Mullvad per device · LDAP admin";
                  };
                }
                {
                  AdGuard = {
                    icon = "adguard-home";
                    href = "https://adguard.home.arpa/";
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
                    href = "https://lldap.home.arpa/";
                    description = "LDAP directory";
                  };
                }
                {
                  LDAP-Login = {
                    icon = "lldap";
                    href = "https://helianthus.jetzt/";
                    description = "LDAP-only app logins";
                  };
                }
              ];
            }
            {
              Communication = [
                {
                  Mastodon = {
                    icon = "mastodon";
                    href = "https://cuddles.jetzt/";
                    description = "Cuddles · LDAP login";
                  };
                }
                {
                  Jitsi = {
                    icon = "jitsi-meet";
                    href = "https://radmobil.casa/";
                    description = "Video meetings";
                  };
                }
                {
                  ntfy = {
                    icon = "ntfy";
                    href = "http://ntfy.home.arpa/";
                    description = "Push notifications";
                  };
                }
              ]
              ++ lib.optional matrix.enable {
                Matrix = {
                  icon = "matrix";
                  href = matrix.settings.public_baseurl;
                  description = "${matrix.settings.server_name} · LDAP homeserver";
                };
              }
              ++ lib.optional mumble.enable {
                Mumble = {
                  icon = "mumble";
                  href = "mumble://${config.networking.hostName}.home.arpa:${toString mumble.port}/";
                  description = "Voice chat · LAN / Tailscale";
                };
              };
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
