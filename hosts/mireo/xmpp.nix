{ pkgs, ... }:
let
  prosody = pkgs.prosody.override { withExtraLuaPackages = p: [ p.lualdap ]; };
  configFile = pkgs.writeText "prosody-xmpp.cfg.lua" ''
    pidfile = "/run/prosody-xmpp/prosody.pid"
    data_path = "/var/lib/prosody-xmpp"
    log = "*syslog"
    admins = { "lucy@nix2twink.gay" }
    authentication = "ldap"
    ldap_server = "ldap://10.8.0.12:3890"
    ldap_base = "ou=people,dc=home,dc=arpa"
    ldap_rootdn = "uid=admin,ou=people,dc=home,dc=arpa"
    ldap_filter = "(&(uid=$user)(memberOf=cn=users,ou=groups,dc=home,dc=arpa))"
    ldap_mode = "bind"
    local ldap_secret = assert(io.open("/run/credentials/prosody-xmpp.service/ldap-bind-password", "r"))
    ldap_password = ldap_secret:read("*a"):gsub("[\r\n]+$", "")
    ldap_secret:close()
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
  # Accounts in the LLDAP users group use their directory password. The bind
  # credential is delivered by systemd, never written to the Nix store.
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

  systemd.services.prosody-xmpp = {
    description = "Federated XMPP server for nix2twink.gay";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "prosody-xmpp-certificates.service"
    ];
    after = [
      "network-online.target"
      "prosody-xmpp-certificates.service"
    ];
    restartTriggers = [ configFile ];
    serviceConfig = {
      User = "prosody";
      Group = "prosody";
      Type = "notify-reload";
      RuntimeDirectory = "prosody-xmpp";
      StateDirectory = "prosody-xmpp";
      Environment = "PROSODY_CONFIG=/etc/prosody-xmpp.cfg.lua";
      LoadCredential = [ "ldap-bind-password:/run/secrets/lldap/admin-password" ];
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
