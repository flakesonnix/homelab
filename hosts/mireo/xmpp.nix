{ pkgs, ... }:
let
  inherit (pkgs) prosody;
  configFile = pkgs.writeText "prosody-xmpp.cfg.lua" ''
    pidfile = "/run/prosody-xmpp/prosody.pid"
    data_path = "/var/lib/prosody-xmpp"
    log = "*syslog"
    admins = { "lucy@nix2twink.gay" }
    authentication = "internal_hashed"
    allow_registration = false
    c2s_require_encryption = true
    s2s_require_encryption = true
    c2s_interfaces = { "127.0.0.1" }
    c2s_ports = { 5223 }
    s2s_interfaces = { "127.0.0.1" }
    s2s_ports = { 5269 }
    modules_enabled = {
      "admin_shell"; "roster"; "saslauth"; "tls"; "dialback"; "disco";
      "carbons"; "csi"; "pep"; "private"; "blocklist"; "vcard_legacy";
      "bookmarks"; "ping"; "mam"; "smacks";
    }
    VirtualHost "nix2twink.gay"
      ssl = {
        key = "/var/lib/prosody-xmpp-tls/nix2twink.gay.key";
        certificate = "/var/lib/prosody-xmpp-tls/nix2twink.gay.crt";
      }
    Component "chat.nix2twink.gay" "muc"
      ssl = {
        key = "/var/lib/prosody-xmpp-tls/chat.nix2twink.gay.key";
        certificate = "/var/lib/prosody-xmpp-tls/chat.nix2twink.gay.crt";
      }
      modules_enabled = { "muc_mam" }
      restrict_room_creation = "local"
  '';
in
{
  # A separate instance preserves Jitsi's localhost-only, non-federated setup.
  # The existing apex and chat DNS records point to gelbetasse; without XMPP
  # SRV records clients/servers use ports 5222/5269 on those names. The VPS
  # needs GatewayPorts clientspecified and both ports open at its provider.
  # Protocol logins cannot do OIDC: local accounts (lucy, test) are
  # provisioned from per-user password files (/run/secrets/sso/users/<id>,
  # declared host-wide) by prosody-provision.service; passwords are hashed
  # with internal_hashed and only arrive via systemd credentials.
  # Back up /var/lib/prosody-xmpp; uploaded files are not configured.
  environment.etc."prosody-xmpp.cfg.lua".source = configFile;

  systemd.services.prosody-xmpp-certificates = {
    description = "Synchronize public XMPP certificates from gelbetasse";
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
      install -d -m 0750 -o root -g prosody /var/lib/prosody-xmpp-tls
      tmp=$(mktemp -d /var/lib/prosody-xmpp-tls/.certs.XXXXXXXX)
      trap 'rm -rf "$tmp"' EXIT
      changed=0
      for domain in nix2twink.gay chat.nix2twink.gay; do
        base="/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$domain/$domain"
        for ext in crt key; do
          runuser -u lucy -- ${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes root@gelbetasse.org "cat $base.$ext" > "$tmp/$domain.$ext"
        done
        openssl x509 -in "$tmp/$domain.crt" -noout -checkhost "$domain" -checkend 86400 >/dev/null
        openssl x509 -in "$tmp/$domain.crt" -pubkey -noout > "$tmp/cert.pub"
        openssl pkey -in "$tmp/$domain.key" -pubout > "$tmp/key.pub"
        cmp -s "$tmp/cert.pub" "$tmp/key.pub"
      done
      for domain in nix2twink.gay chat.nix2twink.gay; do
        for ext in crt key; do
          dest="/var/lib/prosody-xmpp-tls/$domain.$ext"
          if ! cmp -s "$tmp/$domain.$ext" "$dest"; then
            install -m 0640 -o root -g prosody "$tmp/$domain.$ext" "$dest.new"
            mv -f "$dest.new" "$dest"
            changed=1
          fi
        done
      done
      if [ "$changed" = 1 ] && systemctl is-active --quiet prosody-xmpp.service; then
        systemctl --no-block restart prosody-xmpp.service
      fi
    '';
  };
  systemd.timers.prosody-xmpp-certificates = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "12h";
    };
  };

  # Idempotent local-account provisioning: register lucy + test on the
  # prosody domain unless the account already exists. prosodyctl (13.x) has
  # no "user list" command and "register" would silently overwrite an
  # existing password, so existence is checked via the account data file
  # (<data_path>/<host with '.' as %2e>/accounts/<user>.dat) before
  # registering. Rotating a password in sops therefore does not touch an
  # existing account; use `prosodyctl passwd` for that.
  systemd.services.prosody-provision = {
    description = "Provision local XMPP accounts (lucy, test) from sops password files";
    wantedBy = [ "multi-user.target" ];
    before = [ "prosody-xmpp.service" ];
    path = [
      pkgs.coreutils
      prosody
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "prosody";
      Group = "prosody";
      StateDirectory = "prosody-xmpp";
      Environment = "PROSODY_CONFIG=/etc/prosody-xmpp.cfg.lua";
      LoadCredential = [
        "lucy-password:/run/secrets/sso/users/lucy"
        "test-password:/run/secrets/sso/users/test"
      ];
      UMask = "0077";
    };
    script = ''
      set -eu
      domain="nix2twink.gay"
      host_esc=''${domain//./%2e}
      for user in lucy test; do
        account_file="/var/lib/prosody-xmpp/$host_esc/accounts/$user.dat"
        if [ -e "$account_file" ]; then
          echo "prosody user $user@$domain exists, skipping"
          continue
        fi
        password=$(cat "/run/credentials/prosody-provision.service/$user-password")
        test -n "$password"
        ${prosody}/bin/prosodyctl register "$user" "$domain" "$password"
        echo "prosody user $user@$domain created"
      done
    '';
  };

  systemd.services.prosody-xmpp = {
    description = "Federated XMPP server for nix2twink.gay";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "prosody-xmpp-certificates.service"
      "prosody-provision.service"
    ];
    after = [
      "network-online.target"
      "prosody-xmpp-certificates.service"
      "prosody-provision.service"
    ];
    restartTriggers = [ configFile ];
    serviceConfig = {
      User = "prosody";
      Group = "prosody";
      Type = "notify-reload";
      RuntimeDirectory = "prosody-xmpp";
      StateDirectory = "prosody-xmpp";
      Environment = "PROSODY_CONFIG=/etc/prosody-xmpp.cfg.lua";
      ExecStart = "${prosody}/bin/prosody -F";
      Restart = "on-failure";
      RestartSec = "30s";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  };

  # Public TCP passes through the existing VPS, without exposing mireo's WAN.
  systemd.services.prosody-xmpp-forward = {
    description = "Forward public XMPP ports from gelbetasse to mireo";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      User = "lucy";
      ExecStart = "${pkgs.openssh}/bin/ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':5222:127.0.0.1:5223' -R ':5269:127.0.0.1:5269' root@gelbetasse.org";
      Restart = "always";
      RestartSec = "10s";
    };
  };
}
