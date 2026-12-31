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
      p: "ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::1 --dport ${toString p} -j nixos-fw-accept"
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
in
{
  # Stalwart mail server for gelbetasse.org (microVM on br0) — migrated
  # from the hand-installed stalwart.service on the gelbetasse VPS
  # (/etc/stalwart/config.json, RocksDB /var/lib/stalwart/data, certs
  # /opt/stalwart/cert; see stalwart-backup.nix). Public path stays on
  # the VPS (static IP 77.68.49.160 + PTR + INWX wildcard DNS), mail
  # data lives only here:
  #
  #   inbound :25  Internet → VPS postfix → queued on VPS spool when
  #                mireo/tunnel is down (fallback!) → relay via
  #                127.0.0.1:2524 tunnel → guest :25 → mailbox
  #   clients      465/587/993/995/4190 → VPS (ssh -R tunnel below)
  #                → guest listeners (end-to-end TLS + auth at Stalwart)
  #   outbound     guest :25 → DNAT (bottom) → host tunnel 10.8.0.1:2525
  #                → VPS postfix relay (127.0.0.1:2525) → MX delivery
  #                from the VPS IP (PTR/SPF stay valid); when the tunnel
  #                is down Stalwart queues outbound in RocksDB (fallback!)
  #   TLS cert     Caddy on the VPS issues mail.gelbetasse.org (see
  #                hosts/gelbetasse/mail.caddy); mail-certificates below
  #                copies cert+key here every 12h (xmpp.nix pattern)
  #
  # DNS/MX do not change at cutover: *.gelbetasse.org already resolves
  # to the VPS. The guest is autostart=false until the migration steps
  # in mail-backup.nix's header are done; flip it to true as the last
  # cutover step (one-line follow-up).
  #
  # One-time migration (after VPS fragments are installed, see
  # hosts/gelbetasse/mail-postfix.cf + mail.caddy):
  # 1. deploy mireo (this file): guest exists but does not autostart;
  #    mail-certificates starts failing until the VPS Caddy cert for
  #    mail.gelbetasse.org exists — install mail.caddy on the VPS first
  # 2. verify from mireo as lucy: ssh root@10.8.0.42 true (after a manual
  #    first start with `systemctl start microvm@mail.service`)
  # 3. take a final cold snapshot via the stalwart-backup service logic
  #    (VPS stalwart stopped), restic-restore the newest snapshot, copy
  #    var-lib-stalwart/ into the guest volume as
  #    /var/lib/stalwart-mail/data/ (RocksDB; module path below matches
  #    the VPS `data/` subdir name on purpose), chown stalwart-mail
  # 4. translate config.json listeners/ports into the settings below if
  #    the VPS differed (e.g. it had IMAP 143 — this guest deliberately
  #    has no plaintext 143/110 listeners, clients use 993/995)
  # 5. start guest, verify locally (submission 587 + IMAPS 993 login
  #    with a migrated account, local delivery, outbound via VPS relay)
  # 6. start mail-gelbetasse-tunnel, test client ports via the VPS
  # 7. fallback test: stop the tunnel, send inbound mail to
  #    gelbetasse.org — it must spool on the VPS (mailq there), then
  #    deliver within a minute of tunnel restart
  # 8. flip autostart=true, stop+disable stalwart on the VPS (keep its
  #    store as rollback until mail-backup has a verified restore)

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

  # Copy the mail.gelbetasse.org cert+key from the VPS Caddy store every
  # 12h (same pattern as xmpp/radius cert sync): validate host/expiry and
  # that cert and key match, install atomically, restart the guest's
  # stalwart on change (staging then re-copies share → volume).
  systemd.services.mail-certificates = {
    description = "Synchronize mail.gelbetasse.org TLS cert from gelbetasse Caddy";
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
      base="/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/mail.gelbetasse.org/mail.gelbetasse.org"
      for ext in crt key; do
        runuser -u lucy -- ${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes root@gelbetasse.org "cat $base.$ext" > "$tmp/mail.$ext"
      done
      openssl x509 -in "$tmp/mail.crt" -noout -checkhost mail.gelbetasse.org -checkend 86400 >/dev/null
      openssl x509 -in "$tmp/mail.crt" -noout -pubkey > "$tmp/cert.pub"
      openssl pkey -in "$tmp/mail.key" -pubout > "$tmp/key.pub"
      cmp -s "$tmp/cert.pub" "$tmp/key.pub"
      changed=0
      for ext in crt key; do
        dest="/var/lib/mail-tls/$ext.pem"
        if ! cmp -s "$tmp/mail.$ext" "$dest" 2>/dev/null; then
          install -m 0640 "$tmp/mail.$ext" "$dest.new"
          mv -f "$dest.new" "$dest"
          changed=1
        fi
      done
      if [ "$changed" = 1 ]; then
        # Guest may be down pre-cutover (autostart=false); never fail the
        # sync because of that.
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
  # `after` microvm@mail without `wants`: the tunnel must not pull the
  # guest up while autostart=false gates the migration.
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
      # Stays off until the data migration in the header is verified.
      autostart = false;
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
        # Listener/storage schema verified against the pinned
        # stalwart-0.15.5 binary (all keys recognized, implicit-TLS
        # listeners negotiated). No plaintext 143/110 listeners.
        services.stalwart = {
          enable = true;
          # 25.11 → RocksDB storage, user/group/dataDir stalwart-mail
          # (module identifier for pre-26.05 stateVersions).
          stateVersion = "25.11";
          openFirewall = false; # spec tcpPorts + extraCommands govern
          settings = {
            server.hostname = "mail.gelbetasse.org";
            certificate.mail = {
              cert = "%{file:/var/lib/stalwart-mail/tls/cert.pem}%";
              private-key = "%{file:/var/lib/stalwart-mail/tls/key.pem}%";
            };
            server.tls = {
              enable = true;
              certificate = "mail";
              implicit = false;
            };
            server.listener = {
              smtp = {
                bind = [ "0.0.0.0:25" ];
                protocol = "smtp";
              };
              submission = {
                bind = [ "0.0.0.0:587" ];
                protocol = "smtp";
              };
              submissions = {
                bind = [ "0.0.0.0:465" ];
                protocol = "smtp";
                tls.implicit = true;
              };
              imaps = {
                bind = [ "0.0.0.0:993" ];
                protocol = "imap";
                tls.implicit = true;
              };
              pop3s = {
                bind = [ "0.0.0.0:995" ];
                protocol = "pop3";
                tls.implicit = true;
              };
              managesieve = {
                bind = [ "0.0.0.0:4190" ];
                protocol = "managesieve";
              };
              http = {
                bind = [ "0.0.0.0:8080" ];
                protocol = "http";
              };
            };
            # Same subdir name as the VPS store (/var/lib/stalwart/data)
            # so the migration is a plain directory copy.
            store.db.path = "/var/lib/stalwart-mail/data";
          };
        };

        networking.firewall.extraCommands = guestFwRules;

        # Outbound transparent relay: guest port 25 DNATs to the host
        # tunnel endpoint (→ VPS postfix → MX delivery from the VPS IP,
        # PTR/SPF intact). No queue.strategy guessing in TOML; when the
        # tunnel is down the connect fails and Stalwart queues outbound
        # in RocksDB instead. IPv6 port 25 is rejected fast so delivery
        # falls back to the VPS-handled IPv4 path without timeouts.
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

        # Stage the synced cert/key from the virtiofs share into the
        # data volume (vaultwarden/pocket-id pattern). Fails closed:
        # without certs stalwart does not start (no plaintext fallback).
        systemd.services.mail-tls-setup = {
          description = "Stage mail TLS cert/key from share into the data volume";
          before = [ "stalwart.service" ];
          requiredBy = [ "stalwart.service" ];
          script = ''
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/crt.pem /var/lib/stalwart-mail/tls/cert.pem
            install -D -o stalwart-mail -g stalwart-mail -m0400 \
              /run/mail-tls/key.pem /var/lib/stalwart-mail/tls/key.pem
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
