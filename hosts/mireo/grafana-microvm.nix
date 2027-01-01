{
  config,
  lib,
  pkgs,
  frameworkLib,
  ...
}:
let
  inherit (frameworkLib.helpers.secretKeys) mkKeyGenService;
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

  # --- Extended monitoring: every VM (node_exporter, hosts/mireo/
  # microvm-base.nix) + physical LAN devices via blackbox probes.
  # Physical devices have no agent, so reachability/latency/service
  # checks come from blackbox_exporter in this guest; the node jobs
  # only cover hosts we control (mireo, p53, smolkitten, all microVMs
  # incl. this grafana guest; smolkitten runs Fedora's
  # prometheus-node-exporter, firewall-restricted to this guest).
  # ntfy is a DNS alias on the communication guest
  # (.23, see vm-ips.nix) and is not a scrape target of its own.
  vmIps = import ./vm-ips.nix;
  nodeVmIps = builtins.removeAttrs vmIps [ "ntfy" ];

  physicalDevices = [
    {
      name = "mireo";
      ip = "10.8.0.1";
      role = "router";
    }
    {
      name = "p53";
      ip = "10.8.0.176"; # DHCP reservation in mireo settings.nix
      role = "laptop";
    }
    {
      name = "smolkitten";
      ip = "10.8.0.122"; # DHCP reservation in mireo settings.nix
      role = "workstation";
    }
    {
      name = "ff-bb";
      ip = "10.8.0.193"; # Freifunk box (DHCP reservation, settings.nix)
      role = "freifunk";
    }
    {
      name = "ap515";
      ip = "10.8.0.141"; # Aruba AP515 (lucy.services.ap515)
      role = "access-point";
    }
    {
      name = "lexmark";
      ip = "10.8.0.198"; # Lexmark MX410de printer
      role = "printer";
    }
    {
      name = "fritzbox";
      ip = "192.168.178.1"; # upstream WAN gateway
      role = "wan-gateway";
    }
  ];

  icmpTargets =
    physicalDevices
    ++ (lib.mapAttrsToList (name: ip: {
      inherit name ip;
      role = "vm";
    }) nodeVmIps);

  tcpTargets =
    (lib.mapAttrsToList (name: ip: {
      inherit name ip;
      port = 22;
      role = "vm";
    }) nodeVmIps)
    ++ [
      {
        name = "mireo";
        ip = "10.8.0.1";
        port = 22;
        role = "router";
      }
      {
        name = "p53";
        ip = "10.8.0.176";
        port = 22;
        role = "laptop";
      }
      {
        name = "smolkitten";
        ip = "10.8.0.122";
        port = 22;
        role = "workstation";
      }
      {
        name = "smolkitten";
        ip = "10.8.0.122";
        port = 2049; # NFS (smolkitten pool)
        role = "workstation";
      }
      {
        name = "smolkitten";
        ip = "10.8.0.122";
        port = 9090; # Cockpit
        role = "workstation";
      }
      {
        name = "ff-bb";
        ip = "10.8.0.193";
        port = 22;
        role = "freifunk";
      }
      {
        name = "ap515";
        ip = "10.8.0.141";
        port = 4343; # Aruba Instant management
        role = "access-point";
      }
      {
        name = "lexmark";
        ip = "10.8.0.198";
        port = 631; # IPP
        role = "printer";
      }
      {
        name = "cups";
        ip = vmIps.cups;
        port = 631;
        role = "print-server";
      }
      {
        name = "fritzbox";
        ip = "192.168.178.1";
        port = 443;
        role = "wan-gateway";
      }
      {
        name = "grafana";
        ip = "127.0.0.1";
        port = 3000;
        role = "monitoring";
      }
      {
        name = "grafana";
        ip = "127.0.0.1";
        port = 9090;
        role = "monitoring";
      }
    ];

  httpTargets = [
    {
      name = "ff-bb";
      url = "https://10.8.0.193/";
      role = "freifunk";
    }
    {
      name = "lexmark";
      url = "http://10.8.0.198/";
      role = "printer";
    }
    {
      name = "ap515";
      url = "https://10.8.0.141:4343/";
      role = "access-point";
    }
    {
      name = "cups";
      url = "http://${vmIps.cups}:631/";
      role = "print-server";
    }
    {
      name = "fritzbox";
      url = "https://192.168.178.1/";
      role = "wan-gateway";
    }
    {
      name = "smolkitten";
      url = "https://10.8.0.122:9090/";
      role = "workstation"; # Cockpit
    }
  ];

  blackboxRelabel = [
    {
      source_labels = [ "__address__" ];
      target_label = "__param_target";
    }
    {
      target_label = "__address__";
      replacement = "127.0.0.1:9115";
    }
  ];

  blackboxConfigFile = (pkgs.formats.yaml { }).generate "blackbox-exporter.yaml" {
    modules = {
      icmp = {
        prober = "icmp";
        timeout = "5s";
      };
      tcp = {
        prober = "tcp";
        timeout = "5s";
      };
      http = {
        prober = "http";
        timeout = "5s";
        http = {
          method = "GET";
          valid_status_codes = [
            200
            301
            302
            303
            307
            308
          ];
          tls_config.insecure_skip_verify = true;
        };
      };
    };
  };

  # --- Dashboard helpers (schemaVersion 39, same shape as `dashboard`) ---
  ds = {
    type = "prometheus";
    uid = "prometheus";
  };

  statPanel =
    {
      id,
      title,
      expr,
      x,
      y,
      w ? 6,
      h ? 4,
      unit ? "none",
      thresholds ? null,
    }:
    {
      datasource = ds;
      inherit id title;
      type = "stat";
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
      fieldConfig.defaults = {
        color.mode = "thresholds";
        inherit unit;
        thresholds =
          if thresholds == null then
            {
              mode = "absolute";
              steps = [
                {
                  color = "blue";
                  value = null;
                }
              ];
            }
          else
            thresholds;
      };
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
          inherit expr;
          refId = "A";
        }
      ];
    };

  tsPanel =
    {
      id,
      title,
      targets,
      x,
      y,
      w ? 12,
      h ? 8,
      unit ? "none",
    }:
    {
      datasource = ds;
      inherit id title;
      type = "timeseries";
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
      fieldConfig.defaults = {
        color.mode = "palette-classic";
        inherit unit;
      };
      options.legend = {
        displayMode = "list";
        placement = "bottom";
      };
      targets = lib.imap0 (i: t: t // { refId = builtins.elemAt [ "A" "B" "C" "D" ] i; }) targets;
    };

  tablePanel =
    {
      id,
      title,
      expr,
      x,
      y,
      w ? 12,
      h ? 10,
    }:
    {
      datasource = ds;
      inherit id title;
      type = "table";
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
      fieldConfig.defaults = {
        color.mode = "thresholds";
        custom = {
          align = "left";
          filterable = false;
          inspect = false;
        };
        mappings = [ ];
        thresholds = {
          mode = "absolute";
          steps = [
            {
              color = "green";
              value = null;
            }
          ];
        };
      };
      options.showHeader = true;
      targets = [
        {
          inherit expr;
          format = "table";
          instant = true;
          refId = "A";
        }
      ];
    };

  rowPanel =
    {
      id,
      title,
      y,
    }:
    {
      inherit id title;
      type = "row";
      collapsed = false;
      gridPos = {
        h = 1;
        w = 24;
        x = 0;
        inherit y;
      };
      panels = [ ];
    };

  mkDashboard =
    {
      uid,
      title,
      tags,
      panels,
    }:
    {
      annotations.list = [ ];
      editable = true;
      graphTooltip = 1;
      id = null;
      links = [ ];
      liveNow = false;
      inherit
        panels
        tags
        title
        uid
        ;
      refresh = "30s";
      schemaVersion = 39;
      style = "dark";
      templating.list = [ ];
      time = {
        from = "now-6h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      version = 1;
    };

  upDownThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "orange";
        value = 1;
      }
      {
        color = "red";
        value = 3;
      }
    ];
  };

  percentThresholds = {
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

  icmpUpThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "red";
        value = null;
      }
      {
        color = "green";
        value = 1;
      }
    ];
  };

  hostsDashboard = mkDashboard {
    uid = "homelab-hosts";
    title = "Homelab Hosts & VMs";
    tags = [
      "hosts"
      "vms"
      "prometheus"
    ];
    panels = [
      (rowPanel {
        id = 1;
        title = "Übersicht";
        y = 0;
      })
      (statPanel {
        id = 2;
        title = "Node-Targets down";
        # count, not sum: filtered series all have value 0, so
        # sum(up == 0) is always 0. `or vector(0)` keeps the panel
        # at 0 instead of "No data" when nothing is down.
        expr = "count(up{job=~\"router|hosts|vms\"} == 0) or vector(0)";
        x = 0;
        y = 1;
        thresholds = upDownThresholds;
      })
      (statPanel {
        id = 3;
        title = "Node-Targets up";
        expr = "sum(up{job=~\"router|hosts|vms\"})";
        x = 6;
        y = 1;
      })
      (statPanel {
        id = 4;
        title = "ICMP-Ziele down";
        expr = "count(probe_success{job=\"blackbox-icmp\"} == 0) or vector(0)";
        x = 12;
        y = 1;
        thresholds = upDownThresholds;
      })
      (statPanel {
        id = 5;
        title = "ICMP-Ziele gesamt";
        expr = "count(probe_success{job=\"blackbox-icmp\"})";
        x = 18;
        y = 1;
      })
      (rowPanel {
        id = 6;
        title = "Hostmetriken — alle VMs, Router (mireo), p53 & smolkitten (node_exporter)";
        y = 5;
      })
      (tsPanel {
        id = 7;
        title = "CPU % je Host";
        unit = "percent";
        x = 0;
        y = 6;
        targets = [
          {
            expr = "(1 - avg by (host) (rate(node_cpu_seconds_total{host!=\"\",mode=\"idle\"}[5m]))) * 100";
            legendFormat = "{{host}}";
          }
        ];
      })
      (tsPanel {
        id = 8;
        title = "RAM % belegt je Host";
        unit = "percent";
        x = 12;
        y = 6;
        targets = [
          {
            expr = "(1 - (node_memory_MemAvailable_bytes{host!=\"\"} / node_memory_MemTotal_bytes{host!=\"\"})) * 100";
            legendFormat = "{{host}}";
          }
        ];
      })
      (tsPanel {
        id = 9;
        # Guests have no real "/" disk: their rootfs is a tmpfs
        # (microvm.nix), so mountpoint="/" + fstype exclusion left
        # only mireo (ext4 /). Show the fullest real data mount per
        # host (guest ext4 volumes, mireo /); hosts without a data
        # volume (ntp, radius, sshkeys) fall back to their tmpfs /.
        title = "Disk % belegt je Host (Daten-Mount, sonst /)";
        unit = "percent";
        x = 0;
        y = 14;
        targets = [
          {
            expr = "(max by (host) ((1 - (node_filesystem_avail_bytes{host!=\"\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"} / node_filesystem_size_bytes{host!=\"\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"})) * 100)) or (max by (host) ((1 - (node_filesystem_avail_bytes{host!=\"\",mountpoint=\"/\"} / node_filesystem_size_bytes{host!=\"\",mountpoint=\"/\"})) * 100))";
            legendFormat = "{{host}}";
          }
        ];
      })
      (tsPanel {
        id = 10;
        title = "Load (5m) je Host";
        unit = "short";
        x = 12;
        y = 14;
        targets = [
          {
            expr = "node_load5{host!=\"\"}";
            legendFormat = "{{host}}";
          }
        ];
      })
      (tsPanel {
        id = 11;
        title = "Netzwerk RX/TX je Host";
        unit = "Mbps";
        x = 0;
        y = 22;
        w = 24;
        targets = [
          {
            expr = "sum by (host) (rate(node_network_receive_bytes_total{host!=\"\",device!~\"lo|tailscale.*|br.*|vm.*|veth.*\"}[5m])) * 8 / 1000000";
            legendFormat = "{{host}} RX";
          }
          {
            expr = "sum by (host) (rate(node_network_transmit_bytes_total{host!=\"\",device!~\"lo|tailscale.*|br.*|vm.*|veth.*\"}[5m])) * 8 / 1000000";
            legendFormat = "{{host}} TX";
          }
        ];
      })
      (rowPanel {
        id = 12;
        title = "Target-Status";
        y = 30;
      })
      (tablePanel {
        id = 13;
        title = "node_exporter up je Host";
        expr = "up{job=~\"router|hosts|vms\"}";
        x = 0;
        y = 31;
      })
      (tablePanel {
        id = 14;
        title = "ICMP probe_success";
        expr = "probe_success{job=\"blackbox-icmp\"}";
        x = 12;
        y = 31;
      })
    ];
  };

  networkDashboard = mkDashboard {
    uid = "homelab-network";
    title = "Homelab Netzwerk-Geräte";
    tags = [
      "network"
      "blackbox"
      "freifunk"
      "printer"
    ];
    panels = [
      (rowPanel {
        id = 1;
        title = "Physische Geräte (ICMP) — Freifunk, smolkitten, AP, Drucker, Gateway, Router";
        y = 0;
      })
      (statPanel {
        id = 2;
        title = "ff-bb · Freifunk";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"ff-bb\"}";
        x = 0;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 3;
        title = "smolkitten";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"smolkitten\"}";
        x = 4;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 4;
        title = "ap515 · Access Point";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"ap515\"}";
        x = 8;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 5;
        title = "lexmark · Drucker";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"lexmark\"}";
        x = 12;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 6;
        title = "fritzbox · WAN-Gateway";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"fritzbox\"}";
        x = 16;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 7;
        title = "mireo · Router";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"mireo\"}";
        x = 20;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (rowPanel {
        id = 8;
        title = "ICMP-Latenz (alle Geräte & VMs)";
        y = 5;
      })
      (tsPanel {
        id = 9;
        title = "ICMP Latenz ms";
        unit = "ms";
        x = 0;
        y = 6;
        w = 24;
        targets = [
          {
            expr = "probe_duration_seconds{job=\"blackbox-icmp\"} * 1000";
            legendFormat = "{{instance}}";
          }
        ];
      })
      (rowPanel {
        id = 10;
        title = "TCP-Dienste (SSH, IPP/Drucker, AP-Management, NFS, …)";
        y = 14;
      })
      (tablePanel {
        id = 11;
        title = "TCP probe_success je Dienst";
        expr = "probe_success{job=\"blackbox-tcp\"}";
        x = 0;
        y = 15;
      })
      (tsPanel {
        id = 12;
        title = "TCP Dauer ms je Dienst";
        unit = "ms";
        x = 12;
        y = 15;
        targets = [
          {
            expr = "probe_duration_seconds{job=\"blackbox-tcp\"} * 1000";
            legendFormat = "{{instance}}:{{port}}";
          }
        ];
      })
      (rowPanel {
        id = 13;
        title = "HTTP-Dienste (Freifunk, Drucker, AP, CUPS, FritzBox)";
        y = 25;
      })
      (tablePanel {
        id = 14;
        title = "HTTP Status Code";
        expr = "probe_http_status_code{job=\"blackbox-http\"}";
        x = 0;
        y = 26;
        h = 8;
      })
      (tsPanel {
        id = 15;
        title = "HTTP Dauer ms";
        unit = "ms";
        x = 12;
        y = 26;
        w = 12;
        h = 8;
        targets = [
          {
            expr = "probe_duration_seconds{job=\"blackbox-http\"} * 1000";
            legendFormat = "{{instance}}";
          }
        ];
      })
    ];
  };

  # Dedicated workstation dashboard for smolkitten (Fedora host,
  # node_exporter via the "hosts" job below; blackbox probes for
  # ICMP/TCP/HTTP). The exporter has no ZFS pool metrics, so pool
  # capacity comes from node_filesystem_* (fstype="zfs").
  smolkittenDashboard = mkDashboard {
    uid = "smolkitten";
    title = "smolkitten";
    tags = [
      "smolkitten"
      "workstation"
      "hosts"
    ];
    panels = [
      (rowPanel {
        id = 1;
        title = "Übersicht";
        y = 0;
      })
      (statPanel {
        id = 2;
        title = "node_exporter up";
        expr = "up{job=\"hosts\",instance=\"smolkitten\"}";
        x = 0;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 3;
        title = "ICMP erreichbar";
        expr = "probe_success{job=\"blackbox-icmp\",instance=\"smolkitten\"}";
        x = 4;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 4;
        title = "Cockpit TCP 9090";
        expr = "probe_success{job=\"blackbox-tcp\",instance=\"smolkitten\",port=\"9090\"}";
        x = 8;
        y = 1;
        w = 4;
        thresholds = icmpUpThresholds;
      })
      (statPanel {
        id = 5;
        title = "CPU % belegt";
        expr = "(1 - avg(rate(node_cpu_seconds_total{instance=\"smolkitten\",mode=\"idle\"}[5m]))) * 100";
        x = 12;
        y = 1;
        w = 4;
        unit = "percent";
        thresholds = percentThresholds;
      })
      (statPanel {
        id = 6;
        title = "RAM % belegt";
        expr = "(1 - (node_memory_MemAvailable_bytes{instance=\"smolkitten\"} / node_memory_MemTotal_bytes{instance=\"smolkitten\"})) * 100";
        x = 16;
        y = 1;
        w = 4;
        unit = "percent";
        thresholds = percentThresholds;
      })
      (statPanel {
        id = 7;
        title = "Load 5m";
        expr = "node_load5{instance=\"smolkitten\"}";
        x = 20;
        y = 1;
        w = 4;
        unit = "short";
      })
      (rowPanel {
        id = 8;
        title = "System";
        y = 5;
      })
      (tsPanel {
        id = 9;
        title = "CPU % nach Modus";
        unit = "percent";
        x = 0;
        y = 6;
        w = 12;
        targets = [
          {
            expr = "rate(node_cpu_seconds_total{instance=\"smolkitten\",mode=\"user\"}[5m]) * 100";
            legendFormat = "user";
          }
          {
            expr = "rate(node_cpu_seconds_total{instance=\"smolkitten\",mode=\"system\"}[5m]) * 100";
            legendFormat = "system";
          }
          {
            expr = "rate(node_cpu_seconds_total{instance=\"smolkitten\",mode=\"iowait\"}[5m]) * 100";
            legendFormat = "iowait";
          }
          {
            expr = "rate(node_cpu_seconds_total{instance=\"smolkitten\",mode=\"idle\"}[5m]) * 100";
            legendFormat = "idle";
          }
        ];
      })
      (tsPanel {
        id = 10;
        title = "RAM Bytes";
        unit = "bytes";
        x = 12;
        y = 6;
        w = 12;
        targets = [
          {
            expr = "node_memory_MemTotal_bytes{instance=\"smolkitten\"}";
            legendFormat = "gesamt";
          }
          {
            expr = "node_memory_MemTotal_bytes{instance=\"smolkitten\"} - node_memory_MemAvailable_bytes{instance=\"smolkitten\"}";
            legendFormat = "belegt";
          }
          {
            expr = "node_memory_MemAvailable_bytes{instance=\"smolkitten\"}";
            legendFormat = "verfügbar";
          }
        ];
      })
      (tsPanel {
        id = 11;
        title = "Load 1m / 5m / 15m";
        unit = "short";
        x = 0;
        y = 14;
        w = 12;
        targets = [
          {
            expr = "node_load1{instance=\"smolkitten\"}";
            legendFormat = "1m";
          }
          {
            expr = "node_load5{instance=\"smolkitten\"}";
            legendFormat = "5m";
          }
          {
            expr = "node_load15{instance=\"smolkitten\"}";
            legendFormat = "15m";
          }
        ];
      })
      (tsPanel {
        id = 12;
        title = "Netzwerk enp7s0 RX/TX";
        unit = "Mbps";
        x = 12;
        y = 14;
        w = 12;
        targets = [
          {
            expr = "rate(node_network_receive_bytes_total{instance=\"smolkitten\",device=\"enp7s0\"}[5m]) * 8 / 1000000";
            legendFormat = "RX";
          }
          {
            expr = "rate(node_network_transmit_bytes_total{instance=\"smolkitten\",device=\"enp7s0\"}[5m]) * 8 / 1000000";
            legendFormat = "TX";
          }
        ];
      })
      (rowPanel {
        id = 13;
        title = "Speicher";
        y = 22;
      })
      (statPanel {
        id = 14;
        title = "Disk / % belegt";
        expr = "(1 - (node_filesystem_avail_bytes{instance=\"smolkitten\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"} / node_filesystem_size_bytes{instance=\"smolkitten\",mountpoint=\"/\",fstype!~\"tmpfs|overlay\"})) * 100";
        x = 0;
        y = 23;
        w = 8;
        unit = "percent";
        thresholds = percentThresholds;
      })
      (statPanel {
        id = 15;
        title = "ZFS-Mounts max % belegt";
        expr = "max((1 - (node_filesystem_avail_bytes{instance=\"smolkitten\",fstype=\"zfs\"} / node_filesystem_size_bytes{instance=\"smolkitten\",fstype=\"zfs\"})) * 100)";
        x = 8;
        y = 23;
        w = 8;
        unit = "percent";
        thresholds = percentThresholds;
      })
      (statPanel {
        id = 16;
        title = "Uptime Tage";
        expr = "(node_time_seconds{instance=\"smolkitten\"} - node_boot_time_seconds{instance=\"smolkitten\"}) / 86400";
        x = 16;
        y = 23;
        w = 8;
        unit = "none";
      })
      (tsPanel {
        id = 17;
        title = "Disk % je Mountpoint";
        unit = "percent";
        x = 0;
        y = 27;
        w = 24;
        targets = [
          {
            expr = "max by (mountpoint) ((1 - (node_filesystem_avail_bytes{instance=\"smolkitten\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"} / node_filesystem_size_bytes{instance=\"smolkitten\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"})) * 100)";
            legendFormat = "{{mountpoint}}";
          }
        ];
      })
      (tablePanel {
        id = 18;
        title = "Dateisysteme % belegt";
        x = 0;
        y = 35;
        w = 24;
        expr = "max by (mountpoint) ((1 - (node_filesystem_avail_bytes{instance=\"smolkitten\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"} / node_filesystem_size_bytes{instance=\"smolkitten\",fstype!~\"tmpfs|overlay|virtiofs|ramfs\"})) * 100)";
      })
      (rowPanel {
        id = 19;
        title = "Dienste (Blackbox)";
        y = 45;
      })
      (tablePanel {
        id = 20;
        title = "TCP probe_success je Dienst";
        x = 0;
        y = 46;
        w = 24;
        expr = "probe_success{job=\"blackbox-tcp\",instance=\"smolkitten\"}";
      })
      (tablePanel {
        id = 21;
        title = "HTTP Cockpit Status";
        x = 0;
        y = 56;
        w = 24;
        h = 6;
        expr = "probe_http_status_code{job=\"blackbox-http\",instance=\"smolkitten\"}";
      })
    ];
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
  # Pocket-ID OIDC client secret (client `grafana`), staged below.
  sops.templates."grafana/oidc-client-secret".content =
    config.sops.placeholder."grafana/oidc-client-secret";
  sops.templates."grafana/oidc-client-secret".path =
    "/run/secrets/rendered/grafana/oidc-client-secret";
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
            install -D -o grafana -g grafana -m0400 \
              /run/secrets-src/grafana/oidc-client-secret /run/secrets/grafana/oidc-client-secret
          '';
        };

        environment.etc."grafana-dashboards/mireo-router.json".text = dashboard;
        environment.etc."grafana-dashboards-network/hosts.json".text = builtins.toJSON hostsDashboard;
        environment.etc."grafana-dashboards-network/network.json".text = builtins.toJSON networkDashboard;
        environment.etc."grafana-dashboards-network/smolkitten.json".text =
          builtins.toJSON smolkittenDashboard;

        # 1 GiB TSDB volume (see volumes above): bounded retention so the
        # added per-VM/blackbox series cannot fill it. 30s scrapes keep
        # resolution adequate for a homelab overview.
        services.prometheus = {
          enable = true;
          port = 9090;
          retentionTime = "14d";
          extraFlags = [ "--storage.tsdb.retention.size=800MB" ];
          exporters.blackbox = {
            enable = true;
            port = 9115;
            listenAddress = "127.0.0.1";
            configFile = blackboxConfigFile;
          };
          scrapeConfigs = [
            {
              job_name = "router";
              scrape_interval = "30s";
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
              scrape_interval = "30s";
              static_configs = [
                {
                  # DHCP-reserved in mireo settings.nix (p53 WLAN MAC);
                  # a dynamic lease here silently breaks this target.
                  targets = [ "10.8.0.176:9100" ];
                  labels = {
                    instance = "p53";
                    host = "p53";
                  };
                }
                {
                  # smolkitten workstation (DHCP reservation .122):
                  # Fedora prometheus-node-exporter, firewall accepts
                  # :9100 only from this grafana guest (.2).
                  targets = [ "10.8.0.122:9100" ];
                  labels = {
                    instance = "smolkitten";
                    host = "smolkitten";
                  };
                }
              ];
            }
            {
              # Every microVM (nodeVmIps, incl. this grafana guest via
              # its LAN IP). Exporter + source-restricted firewall rule:
              # microvm-base.nix. Sleeping guests report `up == 0`.
              job_name = "vms";
              scrape_interval = "30s";
              static_configs = lib.mapAttrsToList (name: ip: {
                targets = [ "${ip}:9100" ];
                labels = {
                  instance = name;
                  host = name;
                  role = "vm";
                };
              }) nodeVmIps;
            }
            {
              job_name = "blackbox-icmp";
              # Probe results live at /probe; /metrics only serves
              # exporter self-metrics (targets looked "up" while every
              # probe_* panel stayed empty).
              metrics_path = "/probe";
              scrape_interval = "30s";
              params.module = [ "icmp" ];
              static_configs = map (d: {
                targets = [ d.ip ];
                labels = {
                  instance = d.name;
                  host = d.name;
                  inherit (d) role;
                };
              }) icmpTargets;
              relabel_configs = blackboxRelabel;
            }
            {
              job_name = "blackbox-tcp";
              metrics_path = "/probe";
              scrape_interval = "30s";
              params.module = [ "tcp" ];
              static_configs = map (d: {
                targets = [ "${d.ip}:${toString d.port}" ];
                labels = {
                  instance = d.name;
                  host = d.name;
                  inherit (d) role;
                  port = toString d.port;
                };
              }) tcpTargets;
              relabel_configs = blackboxRelabel;
            }
            {
              job_name = "blackbox-http";
              metrics_path = "/probe";
              scrape_interval = "30s";
              params.module = [ "http" ];
              static_configs = map (d: {
                targets = [ d.url ];
                labels = {
                  instance = d.name;
                  host = d.name;
                  inherit (d) role;
                };
              }) httpTargets;
              relabel_configs = blackboxRelabel;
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
            # LDAP (LLDAP) login + Pocket-ID OIDC (client `grafana`,
            # re-enabled 2027-01-01). Keep the login form enabled (no
            # disable_login_form, basic auth stays on): the local admin
            # account is the break-glass login if LDAP/Pocket ID is
            # unavailable.
            "auth.ldap" = {
              enabled = true;
              config_file = "/run/secrets/grafana/ldap.toml";
              allow_sign_up = true;
            };
            "auth.generic_oauth" = {
              enabled = true;
              name = "Pocket ID";
              icon = "signin";
              allow_sign_up = true;
              auto_login = false;
              scopes = "openid email profile groups";
              auth_url = "https://id.helianthus.jetzt/authorize";
              token_url = "https://id.helianthus.jetzt/api/oidc/token";
              api_url = "https://id.helianthus.jetzt/api/oidc/userinfo";
              client_id = "grafana";
              client_secret = "$__file{/run/secrets/grafana/oidc-client-secret}";
              role_attribute_path = "contains(groups[*], 'admins') && 'Admin' || 'Viewer'";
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
                {
                  disableDeletion = false;
                  editable = true;
                  folder = "Netzwerk & Hosts";
                  name = "network";
                  options.path = "/etc/grafana-dashboards-network";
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
