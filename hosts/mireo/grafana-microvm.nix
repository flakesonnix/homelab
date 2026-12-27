{ config, pkgs, ... }:
let
  inherit (import ../../lib/secret-keys.nix pkgs) mkKeyGenService;
  dashboard = builtins.toJSON {
    annotations.list = [ ];
    editable = true;
    graphTooltip = 1;
    id = null;
    links = [ ];
    liveNow = false;
    panels = [
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "palette-classic";
          unit = "Mbps";
        };
        gridPos = {
          h = 8;
          w = 12;
          x = 0;
          y = 0;
        };
        id = 1;
        options.legend = {
          displayMode = "list";
          placement = "bottom";
        };
        targets = [
          {
            expr = "rate(node_network_receive_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[5m]) * 8 / 1000000";
            legendFormat = "WAN RX";
            refId = "A";
          }
          {
            expr = "rate(node_network_transmit_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[5m]) * 8 / 1000000";
            legendFormat = "WAN TX";
            refId = "B";
          }
        ];
        title = "WAN Throughput";
        type = "timeseries";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "palette-classic";
          unit = "Mbps";
        };
        gridPos = {
          h = 8;
          w = 12;
          x = 12;
          y = 0;
        };
        id = 2;
        options.legend = {
          displayMode = "list";
          placement = "bottom";
        };
        targets = [
          {
            expr = "rate(node_network_receive_bytes_total{instance=\"router\",device=\"br0\"}[5m]) * 8 / 1000000";
            legendFormat = "LAN RX";
            refId = "A";
          }
          {
            expr = "rate(node_network_transmit_bytes_total{instance=\"router\",device=\"br0\"}[5m]) * 8 / 1000000";
            legendFormat = "LAN TX";
            refId = "B";
          }
        ];
        title = "LAN Bridge Throughput";
        type = "timeseries";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          max = 100;
          min = 0;
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 70;
              }
              {
                color = "red";
                value = 90;
              }
            ];
          };
          unit = "percent";
        };
        gridPos = {
          h = 6;
          w = 6;
          x = 0;
          y = 8;
        };
        id = 3;
        options = {
          colorMode = "value";
          graphMode = "area";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "(1 - avg(rate(node_cpu_seconds_total{instance=\"router\",mode=\"idle\"}[5m]))) * 100";
            refId = "A";
          }
        ];
        title = "CPU Usage";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          max = 100;
          min = 0;
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 70;
              }
              {
                color = "red";
                value = 90;
              }
            ];
          };
          unit = "percent";
        };
        gridPos = {
          h = 6;
          w = 6;
          x = 6;
          y = 8;
        };
        id = 4;
        options = {
          colorMode = "value";
          graphMode = "area";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "(1 - (node_memory_MemAvailable_bytes{instance=\"router\"} / node_memory_MemTotal_bytes{instance=\"router\"})) * 100";
            refId = "A";
          }
        ];
        title = "Memory Used";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          max = 100;
          min = 0;
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 70;
              }
              {
                color = "red";
                value = 90;
              }
            ];
          };
          unit = "percent";
        };
        gridPos = {
          h = 6;
          w = 6;
          x = 12;
          y = 8;
        };
        id = 5;
        options = {
          colorMode = "value";
          graphMode = "area";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "(1 - (node_filesystem_avail_bytes{instance=\"router\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"} / node_filesystem_size_bytes{instance=\"router\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"})) * 100";
            refId = "A";
          }
        ];
        title = "Disk Used /";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 2;
              }
              {
                color = "red";
                value = 4;
              }
            ];
          };
          unit = "none";
        };
        gridPos = {
          h = 6;
          w = 6;
          x = 18;
          y = 8;
        };
        id = 6;
        options = {
          colorMode = "value";
          graphMode = "area";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "node_load5{instance=\"router\"}";
            refId = "A";
          }
        ];
        title = "Load 5m";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "palette-classic";
          unit = "Mbps";
        };
        gridPos = {
          h = 8;
          w = 24;
          x = 0;
          y = 14;
        };
        id = 7;
        options.legend = {
          displayMode = "list";
          placement = "bottom";
        };
        targets = [
          {
            expr = "rate(node_network_receive_bytes_total{host!=\"mireo\",device!~\"lo|tailscale.*|br.*|vm.*\"}[5m]) * 8 / 1000000";
            legendFormat = "{{host}} {{device}} RX";
            refId = "A";
          }
          {
            expr = "rate(node_network_transmit_bytes_total{host!=\"mireo\",device!~\"lo|tailscale.*|br.*|vm.*\"}[5m]) * 8 / 1000000";
            legendFormat = "{{host}} {{device}} TX";
            refId = "B";
          }
        ];
        title = "Host Traffic";
        type = "timeseries";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds.mode = "absolute";
          thresholds.steps = [
            {
              color = "blue";
              value = null;
            }
          ];
          unit = "decbytes";
        };
        gridPos = {
          h = 4;
          w = 6;
          x = 0;
          y = 22;
        };
        id = 8;
        options = {
          colorMode = "value";
          graphMode = "none";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "increase(node_network_receive_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[24h])";
            refId = "A";
          }
        ];
        title = "WAN RX Today";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds.mode = "absolute";
          thresholds.steps = [
            {
              color = "blue";
              value = null;
            }
          ];
          unit = "decbytes";
        };
        gridPos = {
          h = 4;
          w = 6;
          x = 6;
          y = 22;
        };
        id = 9;
        options = {
          colorMode = "value";
          graphMode = "none";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "increase(node_network_transmit_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[24h])";
            refId = "A";
          }
        ];
        title = "WAN TX Today";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds.mode = "absolute";
          thresholds.steps = [
            {
              color = "blue";
              value = null;
            }
          ];
          unit = "decbytes";
        };
        gridPos = {
          h = 4;
          w = 6;
          x = 12;
          y = 22;
        };
        id = 10;
        options = {
          colorMode = "value";
          graphMode = "none";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "increase(node_network_receive_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[30d])";
            refId = "A";
          }
        ];
        title = "WAN RX 30d";
        type = "stat";
      }
      {
        datasource = {
          type = "prometheus";
          uid = "prometheus";
        };
        fieldConfig.defaults = {
          color.mode = "thresholds";
          thresholds.mode = "absolute";
          thresholds.steps = [
            {
              color = "blue";
              value = null;
            }
          ];
          unit = "decbytes";
        };
        gridPos = {
          h = 4;
          w = 6;
          x = 18;
          y = 22;
        };
        id = 11;
        options = {
          colorMode = "value";
          graphMode = "none";
          justifyMode = "auto";
          orientation = "auto";
          reduceOptions = {
            calcs = [ "lastNotNull" ];
            fields = "";
            values = false;
          };
        };
        targets = [
          {
            expr = "increase(node_network_transmit_bytes_total{instance=\"router\",device=~\"enp[34]s0\"}[30d])";
            refId = "A";
          }
        ];
        title = "WAN TX 30d";
        type = "stat";
      }
    ];
    refresh = "10s";
    schemaVersion = 39;
    style = "dark";
    tags = [
      "router"
      "mireo"
    ];
    templating.list = [ ];
    time = {
      from = "now-6h";
      to = "now";
    };
    timepicker = { };
    timezone = "browser";
    title = "Mireo Router";
    uid = "mireo-router";
    version = 1;
  };
in
{
  # Rendered LDAP config (bind password via sops placeholder, never
  # in the store); staged into /run/secrets/grafana/ldap.toml below.
  sops.templates."grafana/ldap-config".content = ''
    [[servers]]
    host = "${(import ./vm-ips.nix).lldap}"
    port = 3890
    use_ssl = false
    start_tls = false
    bind_dn = "uid=admin,ou=people,dc=home,dc=arpa"
    bind_password = "${config.sops.placeholder."lldap/admin-password"}"
    search_filter = "(memberOf=cn=users,ou=groups,dc=home,dc=arpa)"
    search_base_dns = ["ou=people,dc=home,dc=arpa"]

    [servers.attributes]
    name = "displayName"
    username = "uid"
    email = "mail"

    [[servers.group_mappings]]
    group_dn = "cn=admins,ou=groups,dc=home,dc=arpa"
    org_role = "Admin"

    [[servers.group_mappings]]
    group_dn = "cn=users,ou=groups,dc=home,dc=arpa"
    org_role = "Editor"
  '';
  # Explicit path (see communication-microvm.nix): share source is
  # /run/secrets/rendered/grafana.
  sops.templates."grafana/ldap-config".path = "/run/secrets/rendered/grafana/ldap-config";
  imports = [
    (import ./mk-microvm.nix {
      name = "grafana";
      ip = (import ./vm-ips.nix).grafana;
      mem = 768;
      vcpu = 2;
      tcpPorts = [
        22
        3000
        9090
      ];
      volumes = [
        {
          image = "grafana-data.img";
          mountPoint = "/var/lib/grafana";
          size = 1024;
          user = "grafana";
          group = "grafana";
        }
        {
          image = "prometheus-data.img";
          mountPoint = "/var/lib/prometheus2";
          size = 1024;
          user = "prometheus";
          group = "prometheus";
        }
      ];
      shares = [
        {
          tag = "grafana-secrets";
          source = "/run/secrets/rendered/grafana";
          # Share mounts here (not /run/secrets/grafana) so the staging
          # service can copy into tmpfs at /run/secrets/grafana/*.
          mountPoint = "/run/secrets-src/grafana";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          (import ./ldap-web-guard.nix [
            3000
            9090
          ])
          (mkKeyGenService {
            serviceName = "grafana";
            secretFile = "/var/lib/grafana/secret.key";
            user = "grafana";
            group = "grafana";
            bytes = 48;
            format = "base64";
            # Self-heal stale root-owned keys (seen 2026-09-14: grafana
            # runs as user grafana and died with permission denied).
            extraCommands = "chown grafana:grafana /var/lib/grafana/secret.key";
          })
        ];
        # Stage the OIDC client secret only at runtime, never in the store.
        # (same EOPNOTSUPP-safe pattern as pocket-id-secrets-setup: guest root
        # stages once from the virtiofs share, grafana only ever reads the
        # tmpfs copy in /run/secrets/grafana).
        systemd.services.grafana-secrets-setup = {
          description = "Stage Grafana secrets from virtiofs share into tmpfs";
          before = [ "grafana.service" ];
          requiredBy = [ "grafana.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            install -D -o grafana -g grafana -m0400 \
              /run/secrets-src/grafana/ldap-config /run/secrets/grafana/ldap.toml
          '';
        };

        environment.etc."grafana-dashboards/mireo-router.json".text = dashboard;

        services.prometheus = {
          enable = true;
          port = 9090;
          scrapeConfigs = [
            {
              job_name = "router";
              static_configs = [
                {
                  targets = [ "10.8.0.1:9100" ];
                  labels = {
                    instance = "router";
                    host = "mireo";
                  };
                }
              ];
            }
            {
              job_name = "hosts";
              static_configs = [
                {
                  targets = [ "10.8.0.176:9100" ];
                  labels = {
                    instance = "p53";
                    host = "p53";
                  };
                }
              ];
            }
          ];
        };

        services.grafana = {
          enable = true;
          dataDir = "/var/lib/grafana";
          settings = {
            analytics.reporting_enabled = false;
            server = {
              http_addr = "0.0.0.0";
              http_port = 3000;
              domain = "grafana.home.arpa";
              root_url = "https://grafana.home.arpa/";
            };
            users = {
              default_theme = "dark";
              viewers_can_edit = false;
            };
            "auth.anonymous" = {
              enabled = false;
            };
            # LDAP (LLDAP) login only (Pocket-ID OIDC retired 410).
            # Keep the login form enabled (no disable_login_form, basic
            # auth stays on): the local admin account is the break-glass
            # login if LDAP is unavailable.
            "auth.ldap" = {
              enabled = true;
              config_file = "/run/secrets/grafana/ldap.toml";
              allow_sign_up = true;
            };
            auth = {
              # Long-lived sessions: re-login at most every 30 inactive
              # days, hard cap 180 days since login.
              login_maximum_inactive_lifetime_duration = "30d";
              login_maximum_lifetime_duration = "180d";
              cookie_samesite = "lax";
            };
            security = {
              # File provider: key generated at activation (grafana-secret-key.service)
              secret_key = "$__file{/var/lib/grafana/secret.key}";
              disable_initial_admin_creation = true;
              cookie_secure = true;
            };
          };
          provision = {
            enable = true;
            datasources.settings = {
              apiVersion = 1;
              datasources = [
                {
                  access = "proxy";
                  isDefault = true;
                  name = "Prometheus";
                  type = "prometheus";
                  uid = "prometheus";
                  url = "http://127.0.0.1:9090";
                }
              ];
            };
            dashboards.settings = {
              apiVersion = 1;
              providers = [
                {
                  disableDeletion = false;
                  editable = true;
                  folder = "Router";
                  name = "router";
                  options.path = "/etc/grafana-dashboards";
                  orgId = 1;
                  type = "file";
                }
              ];
            };
          };
        };
      };
    })
  ];
}
