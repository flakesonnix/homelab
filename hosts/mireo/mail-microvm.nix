{
  config,
  lib,
  pkgs,
  ...
}:
let
  vmIp = (import ./vm-ips.nix).mail; # 10.8.0.42
  vmUla = "fd00:cafe:1::42";
  mailPorts = [
    25
    465
    587
    993
    995
    4190
    8080
  ];
  # Guest firewall: mail ports only from mireo itself (.1) — every public
  # path terminates here first (SSH tunnels / host Caddy), never LAN-wide.
  guestFwRules =
    lib.concatMapStringsSep "\n" (
      p: "iptables -w -A nixos-fw -p tcp -s 10.8.0.1 --dport ${toString p} -j nixos-fw-accept"
    ) mailPorts
    + "\n"
    + lib.concatMapStringsSep "\n" (
      p: "ip6iptables -w -A nixos-fw -p tcp -s fd00:cafe:1::1 --dport ${toString p} -j nixos-fw-accept"
    ) mailPorts;
  clientPorts = [
    465
    587
    993
    995
    4190
  ];
  tunnelForwards = lib.concatMapStringsSep " " (
    p: "-R ':${toString p}:${vmIp}:${toString p}'"
  ) clientPorts;
  # Stalwart 0.16 (VPS binary 0.16.1, guest package stalwart_0_16):
  # the JSON file config is only a store pointer — listeners, domains,
  # accounts and DKIM live inside the RocksDB store itself. The guest
  # therefore mirrors the VPS layout exactly instead of generating
  # listener config: same store path shape (data/), same cert paths
  # (/opt/stalwart/cert/<name>.pem), same unit shape as the VPS unit.
  stalwartConfigJson = pkgs.writeText "stalwart-config.json" (
    builtins.toJSON {
      "@type" = "RocksDb";
      path = "/var/lib/stalwart-mail/data";
    }
  );
in
{
  # Stalwart mail server for gelbetasse.org (microVM on br0) — migrated
  # from the hand-installed stalwart.service on the gelbetasse VPS
  # (0.16.1; config.json store pointer → RocksDB /var/lib/stalwart/
  # data, env file with only STALWART_RECOVERY_MODE_PORT, certs in
  # /opt/stalwart/cert/<mail|mx1>.gelbetasse.org{.pem,.key.pem} — byte-
  # identical copies of the VPS Caddy store certs, verified by serial).
  # Public path stays on the VPS (static IP 77.68.49.160 + PTR + INWX
  # wildcard DNS), mail data lives only here:
  #
  #   inbound :25  Internet → VPS postfix → queued on VPS spool when
  #                mireo/tunnel is down (fallback!) → relay via
  #                127.0.0.1:2524 tunnel → guest :25 → mailbox
  #   clients      465/587/993/995/4190 → VPS (ssh -R tunnel below)
  #                → guest listeners (end-to-end TLS + auth at Stalwart)
  #   outbound     guest :25 → DNAT (below) → host tunnel 10.8.0.1:2525
  #                → VPS postfix relay (127.0.0.1:2525) → MX delivery
  #                from the VPS IP (PTR/SPF stay valid); tunnel down ⇒
  #                Stalwart queues outbound in RocksDB (fallback!)
  #   TLS certs    VPS Caddy issues mail+mx1.gelbetasse.org (certs exist
  #                in its store); mail-certificates below copies both
  #                pairs here every 12h (xmpp.nix pattern) and the guest
  #                stages them at the DB-referenced /opt/stalwart/cert/
  #
  # DNS/MX do not change at cutover: *.gelbetasse.org already resolves
  # to the VPS. Plaintext IMAP 143 / POP3 110 stay closed (DB config on
  # the VPS has no such listeners either; clients use 993/995).
  #
  # One-time migration (VPS fragments first, see
  # hosts/gelbetasse/mail-postfix.cf; install mail.caddy ONLY if no
  # mail/mx1 block exists in the VPS Caddyfile yet — caddy validate
  # fails on duplicates):
  # 1. deploy mireo (this file); guest boots with an empty store
  # 2. verify from mireo as lucy: ssh root@10.8.0.42 true
  # 3. with VPS stalwart STOPPED (cold): take a snapshot via the
  #    stalwart-backup logic, restic-restore the newest, copy
  #    var-lib-stalwart/ into the guest volume /var/lib/stalwart-mail/
  #    (data/ = RocksDB, stalwart.env at the volume root) and chown
  #    stalwart-mail. Do NOT copy the VPS systemd override.conf — it
  #    carries a plaintext STALWART_RECOVERY_ADMIN password; rotate
  #    that password on the VPS separately and set a fresh one on the
  #    guest only if ever needed (generated on mireo, never in git)
  # 4. start guest stalwart; verify listeners match the VPS (25/465/
  #    587/993/995/4190 + loopback-only webadmin), log a migrated
  #    account in via IMAPS, local delivery, outbound via VPS relay
  # 5. start mail-gelbetasse-tunnel; test client ports via the VPS
  # 6. fallback test: stop the tunnel, send inbound mail — it must
  #    spool on the VPS (mailq there) and deliver after tunnel restart
  # 7. stop+disable stalwart on the VPS (keep /var/lib/stalwart as
  #    rollback until mail-backup has a verified restore)

  # Stable SSH host keys + TLS share dir before virtiofsd opens them
  # (vaultwarden-microvm.nix pattern).
  systemd.services.mail-host-keys = {
    description = "Provision stable SSH host keys and TLS share dir for the mail guest";
    requiredBy = [ "microvm-virtiofsd@mail.service" ];
    before = [ "microvm-virtiofsd@mail.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/mail/ssh-host-keys
      install -d -m 0700 "$dir"
      install -d -m 0750 /var/lib/mail-tls
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };

  # Copy both cert pairs from the VPS Caddy store every 12h (same
  # pattern as xmpp/radius cert sync): validate host/expiry and that
  # cert and key match, install atomically, restart guest stalwart on
  # change (staging then re-copies share → /opt/stalwart/cert volume).
  systemd.services.mail-certificates = {
    description = "Synchronize mail/mx1 TLS certs from gelbetasse Caddy";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    path = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.openssl
      pkgs.util-linux
      pkgs.systemd
    ];
    script = ''
      set -eu
      install -d -m 0750 /var/lib/mail-tls
      tmp=$(mktemp -d /var/lib/mail-tls/.certs.XXXXXXXX)
      trap 'rm -rf "$tmp"' EXIT
      changed=0
      for name in mail.gelbetasse.org mx1.gelbetasse.org; do
        short="''${name%%.*}"
        base="/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$name/$name"
        for ext in crt key; do
          runuser -u lucy -- ${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes root@gelbetasse.org "cat $base.$ext" > "$tmp/$short.$ext"
        done
        openssl x509 -in "$tmp/$short.crt" -noout -checkhost "$name" -checkend 86400 >/dev/null
        openssl x509 -in "$tmp/$short.crt" -noout -pubkey > "$tmp/cert.pub"
        openssl pkey -in "$tmp/$short.key" -pubout > "$tmp/key.pub"
        cmp -s "$tmp/cert.pub" "$tmp/key.pub"
        for ext in crt key; do
          dest="/var/lib/mail-tls/$short.$ext"
          if ! cmp -s "$tmp/$short.$ext" "$dest" 2>/dev/null; then
            install -m 0640 "$tmp/$short.$ext" "$dest.new"
            mv -f "$dest.new" "$dest"
            changed=1
          fi
        done
      done
      if [ "$changed" = 1 ]; then
        # Guest may be down pre-cutover; never fail the sync for that.
        runuser -u lucy -- ${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes root@${vmIp} \
          ${pkgs.systemd}/bin/systemctl restart stalwart.service || true
      fi
    '';
  };
  systemd.timers.mail-certificates = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "12h";
    };
  };

  # All public paths between gelbetasse (front) and this VM in one
  # supervised tunnel (xmpp/rustdesk pattern). Restart=always is the
  # tunnel-level fallback; mail itself falls back to the VPS postfix
  # spool (inbound) and to Stalwart's RocksDB queue (outbound).
  systemd.services.mail-gelbetasse-tunnel = {
    description = "Forward gelbetasse mail ports to the mail VM and relay outbound via VPS postfix";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "microvm@mail.service"
    ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      User = "lucy";
      ExecStart = "${pkgs.openssh}/bin/ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes ${tunnelForwards} -R '127.0.0.1:2524:${vmIp}:25' -L '10.8.0.1:2525:127.0.0.1:2525' root@gelbetasse.org";
      Restart = "always";
      RestartSec = "10s";
    };
  };

  # The tunnel's outbound-relay listen port (10.8.0.1:2525) is reachable
  # from the trusted br0 LAN; only the mail VM may use it as a relay
  # (iventoy.nix guard pattern). Everything else on br0 is dropped.
  networking.nftables.tables."mail-relay-guard" = {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority -10; policy accept;
        iifname "br0" tcp dport 2525 ip saddr != ${vmIp} drop
        iifname "br0" tcp dport 2525 ip6 saddr != ${vmUla} drop
      }
    '';
  };

  imports = [
    (import ./mk-microvm.nix {
      name = "mail";
      ip = vmIp;
      mem = 1024;
      vcpu = 2;
      autostart = true;
      # 22 (SSH, key-only root from microvm-base) LAN-wide in the guest;
      # mail ports are source-pinned to mireo (.1) via extraCommands.
      tcpPorts = [ 22 ];
      volumes = [
        {
          image = "mail-data.img";
          mountPoint = "/var/lib/stalwart-mail";
          size = 4096;
          user = "stalwart-mail";
          group = "stalwart-mail";
        }
        {
          # DB-referenced absolute cert paths (/opt/stalwart/cert/...):
          # same volume-at-config-path pattern as cups /etc/cups.
          image = "mail-certs.img";
          mountPoint = "/opt/stalwart/cert";
          size = 64;
          user = "stalwart-mail";
          group = "stalwart-mail";
        }
      ];
      shares = [
        {
          tag = "mail-tls";
          source = "/var/lib/mail-tls";
          mountPoint = "/run/mail-tls";
          readOnly = true;
        }
      ];
      config = {
        users.users.stalwart-mail = {
          isSystemUser = true;
          group = "stalwart-mail";
          home = "/var/lib/stalwart-mail";
        };
        users.groups.stalwart-mail = { };

        # Store-pointer JSON only ({"@type":"RocksDb",...}); all server
        # config comes from the migrated RocksDB. The nixpkgs
        # services.stalwart module generates TOML, which 0.16 rejects —
        # hence the hand-written unit below (VPS unit shape + module
        # hardening), ExecStart verified against stalwart 0.16.27.
        environment.etc."stalwart/config.json".source = stalwartConfigJson;
        environment.systemPackages = [ pkgs.stalwart_0_16 ];

        systemd.services.stalwart = {
          description = "Stalwart Server";
          wantedBy = [ "multi-user.target" ];
          after = [
            "local-fs.target"
            "network.target"
          ];
          serviceConfig = {
            Type = "simple";
            LimitNOFILE = 65536;
            KillMode = "process";
            KillSignal = "SIGINT";
            Restart = "on-failure";
            RestartSec = 5;
            SyslogIdentifier = "stalwart-mail";
            ExecStartPre = "${lib.getExe' pkgs.coreutils "mkdir"} -p /var/lib/stalwart-mail/data /opt/stalwart/cert";
            ExecStart = "${lib.getExe pkgs.stalwart_0_16} --config=/etc/stalwart/config.json";
            # Migrated stalwart.env (volume root) if present; contains
            # only STALWART_RECOVERY_MODE_PORT on the VPS.
            EnvironmentFile = "-/var/lib/stalwart-mail/stalwart.env";
            ReadWritePaths = [
              "/var/lib/stalwart-mail"
              "/opt/stalwart/cert"
            ];
            CacheDirectory = "stalwart-mail";
            User = "stalwart-mail";
            Group = "stalwart-mail";
            AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
            CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
            DeviceAllow = [ "" ];
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            PrivateDevices = true;
            PrivateUsers = false;
            ProcSubset = "pid";
            PrivateTmp = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectProc = "invisible";
            ProtectSystem = "strict";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
            ];
            UMask = "0077";
          };
        };

        networking.firewall.extraCommands = guestFwRules;

        # Outbound transparent relay: guest port 25 DNATs to the host
        # tunnel endpoint (→ VPS postfix → MX delivery from the VPS IP,
        # PTR/SPF intact). Tunnel down ⇒ connect fails and Stalwart
        # queues outbound in RocksDB instead. IPv6 port 25 is rejected
        # fast so delivery falls back to the VPS IPv4 path.
        systemd.services.mail-outbound-relay = {
          description = "Redirect outbound SMTP via the gelbetasse relay tunnel";
          wantedBy = [ "multi-user.target" ];
          before = [ "stalwart.service" ];
          requiredBy = [ "stalwart.service" ];
          serviceConfig.Type = "oneshot";
          serviceConfig.RemainAfterExit = true;
          script = ''
            ${pkgs.iptables}/bin/iptables -t nat -A OUTPUT -p tcp --dport 25 \
              -j DNAT --to-destination 10.8.0.1:2525
            ${pkgs.iptables}/bin/ip6tables -A OUTPUT -p tcp --dport 25 \
              -j REJECT --reject-with tcp-reset
          '';
        };

        # Stage synced certs from the virtiofs share onto the cert
        # volume at the DB-referenced absolute paths (vaultwarden
        # staging pattern). Fails closed: no certs ⇒ no start.
        systemd.services.mail-tls-setup = {
          description = "Stage mail TLS certs from share into /opt/stalwart/cert";
          before = [ "stalwart.service" ];
          requiredBy = [ "stalwart.service" ];
          script = ''
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/mail.crt /opt/stalwart/cert/mail.gelbetasse.org.pem
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/mail.key /opt/stalwart/cert/mail.gelbetasse.org.key.pem
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/mx1.crt /opt/stalwart/cert/mx1.gelbetasse.org.pem
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/mx1.key /opt/stalwart/cert/mx1.gelbetasse.org.key.pem
          '';
        };

        # Journal on the tmpfs guest root must stay capped (mail logs
        # are verbose); SSH gets the usual key-only base plus a retry cap.
        services.journald.settings.Journal = {
          RuntimeMaxUse = "200M";
          SystemMaxUse = "500M";
        };
        systemd.coredump.enable = false;
        services.openssh.settings.MaxAuthTries = 3;
      };
    })
  ];
}
