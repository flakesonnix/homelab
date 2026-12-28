# Vaultwarden password manager (microVM on br0) — migrated 2026-12-28
# from the Docker container on the gelbetasse VPS (/opt/vaultwarden,
# vaultwarden/server 1.37.1, 127.0.0.1:8222) to mireo. Public path is
# unchanged: gelbetasse Caddy terminates TLS for vault.gelbetasse.org
# and proxies over Tailscale to mireo Caddy (http://vault.gelbetasse.org
# in data/hosts/mireo/settings.nix), which proxies to this guest.
# hosts/gelbetasse/vault.caddy is the VPS-side fragment.
#
# Config parity with the old compose.yaml: DOMAIN
# https://vault.gelbetasse.org, signups + invitations off, signup domain
# whitelist gelbetasse.org, websocket on (1.37 renamed the old
# WEBSOCKET_ENABLED compose var to ENABLE_WEBSOCKET; it is also the
# upstream default since the notifications hub merged into the main
# Rocket port). No SMTP was configured on the VPS — keep it that way
# unless mail notifications are wanted explicitly.
#
# Secrets: ADMIN_TOKEN (argon2id hash, migrated from the VPS compose
# file) lives in host sops (vaultwarden/admin-token), rendered to
# /run/secrets/rendered/vaultwarden/environment and staged into guest
# tmpfs by vaultwarden-secrets-setup (same pattern as pocket-id);
# the guest only sees /run/vaultwarden/environment.
#
# Data: /var/lib/vaultwarden is the data volume (db.sqlite3, rsa_key,
# icon_cache, attachments/). There is no automatic backup (repo-wide
# mireo policy, see wiki betrieb/sicherung): stop the guest and copy
# vaultwarden-data.img off-host for a consistent backup. The daily
# tar backup on gelbetasse (vaultwarden-backup.timer, 14 retained)
# ended with the migration — its last copies stay on the VPS.
#
# One-time migration (already executed 2026-12-28):
# 1. deploy mireo (guest boots with an empty volume, creates its DB)
# 2. stop guest + old container, copy /opt/vaultwarden/data into the
#    guest volume (db.sqlite3 + -wal/-shm + rsa_key.pem + icon_cache),
#    chown vaultwarden:vaultwarden
# 3. start guest, verify /alive on http://10.8.0.40:8222 from mireo
# 4. on gelbetasse: install hosts/gelbetasse/vault.caddy as
#    /etc/caddy/conf.d/vault.caddy, remove the old inline
#    vault.gelbetasse.org block (127.0.0.1:8222) from the Caddyfile,
#    `caddy validate` + reload; then stop+disable the Docker container
#    (keep /opt/vaultwarden as rollback until clients verify)
{
  config,
  pkgs,
  ...
}:
let
  vmIp = (import ./vm-ips.nix).vaultwarden;
in
{
  # Explicit path: share source is /run/secrets/rendered/vaultwarden
  # (sops-nix default path changed across versions, see
  # communication-microvm.nix / pocket-id-microvm.nix).
  sops.templates."vaultwarden/environment" = {
    path = "/run/secrets/rendered/vaultwarden/environment";
    content = "ADMIN_TOKEN=${config.sops.placeholder."vaultwarden/admin-token"}\n";
  };

  # The shared base expects host-provisioned SSH keys. Create this
  # guest's keys idempotently before virtiofsd opens its source
  # directory (same pattern as the nanobot guest).
  systemd.services.vaultwarden-host-keys = {
    description = "Provision stable SSH host keys for the vaultwarden guest";
    requiredBy = [ "microvm-virtiofsd@vaultwarden.service" ];
    before = [ "microvm-virtiofsd@vaultwarden.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/vaultwarden/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };

  imports = [
    (import ./mk-microvm.nix {
      name = "vaultwarden";
      ip = vmIp;
      mem = 512;
      vcpu = 1;
      # 8222 is opened in the guest firewall for mireo (.1) only below:
      # Caddy on the host is the sole intended caller.
      tcpPorts = [ 22 ];
      volumes = [
        {
          image = "vaultwarden-data.img";
          mountPoint = "/var/lib/vaultwarden";
          size = 2048;
          user = "vaultwarden";
          group = "vaultwarden";
        }
      ];
      shares = [
        {
          tag = "vaultwarden-secrets";
          source = "/run/secrets/rendered/vaultwarden";
          mountPoint = "/run/secrets/vaultwarden";
          readOnly = true;
        }
      ];
      config = {
        # Stage the host-rendered secrets into guest tmpfs (direct
        # virtiofs reads fail for some tools; root stages once,
        # vaultwarden only ever sees /run/vaultwarden).
        systemd.services.vaultwarden-secrets-setup = {
          description = "Stage Vaultwarden secrets from virtiofs share into tmpfs";
          before = [ "vaultwarden.service" ];
          requiredBy = [ "vaultwarden.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            mkdir -p /run/vaultwarden
            install -D -o vaultwarden -g vaultwarden -m0400 \
              /run/secrets/vaultwarden/environment /run/vaultwarden/environment
          '';
        };
        networking.firewall.extraCommands = ''
          iptables -w -A nixos-fw -p tcp -s 10.8.0.1 --dport 8222 -j nixos-fw-accept
          ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::1 --dport 8222 -j nixos-fw-accept
        '';
        services.vaultwarden = {
          enable = true;
          environmentFile = "/run/vaultwarden/environment";
          config = {
            DOMAIN = "https://vault.gelbetasse.org";
            SIGNUPS_ALLOWED = false;
            SIGNUPS_DOMAINS_WHITELIST = "gelbetasse.org";
            INVITATIONS_ALLOWED = false;
            ENABLE_WEBSOCKET = true;
            # Bind the guest LAN IP (not upstream's ::1 default): host
            # Caddy proxies here; the guest firewall limits 8222 to mireo.
            ROCKET_ADDRESS = "0.0.0.0";
            ROCKET_PORT = 8222;
            LOG_LEVEL = "warn";
          };
        };
      };
    })
  ];
}
