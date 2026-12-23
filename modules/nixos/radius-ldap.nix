# WPA-Enterprise via EAP-TTLS/PAP against local accounts, in a
# self-contained configDir.
#
# Protocol logins cannot do OIDC, so users authenticate with local
# accounts provisioned from per-user password files
# (/run/secrets/sso/users/<id>, sops keys lldap/users/<id>): the
# freeradius ExecStartPre renders them into a FreeRADIUS `users` file
# (/run/radius/users, Cleartext-Password) consumed by rlm_files, and the
# stored cleartext is checked by rlm_pap inside the encrypted EAP tunnel
# (TTLS/PAP, never PEAP/MSCHAPv2 and never plain PAP off-LAN).
#
# All state (config + TLS material) lives under /var/lib/freeradius, generated
# at runtime.  Clients must trust the Let's Encrypt certificate for
# nix2twink.gay.  The AP secret and the per-user passwords arrive via sops
# templates/systemd credentials, never through the Nix store.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.radius;
  stateDir = "/var/lib/freeradius";
  configDir = "${stateDir}/raddb";
  # Local accounts provisioned from sops password files (guest secret
  # paths, declared by the importing microVM). Credential names in the
  # freeradius unit are "<user>-password".
  provisionedUsers = [
    "lucy"
    "test"
  ];
  usersFile = "/run/radius/users";
  # The AP and the laptop validate this name in the Let's Encrypt certificate.
  serverName = "nix2twink.gay";
  radiusd = "${pkgs.freeradius}/bin/radiusd";
  # APs are LAN-only; no public listener in front of the RADIUS ports.
  listenAddress = "10.8.0.37";
  # Public certificate + key, synced from the Caddy installation on gelbetasse.
  # The certificate file contains the full chain (leaf + intermediates).
  certBase = "/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/nix2twink.gay/nix2twink.gay";
  tlsDir = "${stateDir}/tls";

  radiusdConf = ''
    prefix = ${pkgs.freeradius}
    exec_prefix = ${pkgs.freeradius}
    sysconfdir = ${configDir}
    localstatedir = ${stateDir}
    logdir = ${stateDir}/log
    raddbdir = ${configDir}
    radacctdir = ${stateDir}/log/radacct
    name = radiusd
    confdir = ${configDir}
    modconfdir = ${configDir}/mods-config
    certdir = ${stateDir}/tls
    cadir = ${stateDir}/tls
    run_dir = /run/radiusd
    db_dir = ${stateDir}
    libdir = ${pkgs.freeradius}/lib
    pidfile = /run/radiusd/radiusd.pid
    max_request_time = 30
    cleanup_delay = 5
    max_requests = 1024
    hostname_lookups = no
    regular_expressions = yes
    extended_expressions = yes
    log {
      destination = file
      file = ${stateDir}/log/radius.log
      syslog_facility = daemon
      stripped_names = no
      auth = yes
      auth_badpass = no
      auth_goodpass = no
    }
    checkrad = ${pkgs.freeradius}/sbin/checkrad
    security {
      max_attributes = 200
      reject_delay = 1
      status_server = no
    }
    proxy_requests = no
    modules {
      $INCLUDE ${configDir}/mods/always
      $INCLUDE ${configDir}/mods/eap
      $INCLUDE ${configDir}/mods/expiration
      $INCLUDE ${configDir}/mods/files
      $INCLUDE ${configDir}/mods/logintime
      $INCLUDE ${configDir}/mods/pap
    }
    instantiate { }
    policy {
      $INCLUDE ${configDir}/policy.d/
    }
    $INCLUDE ${configDir}/clients.conf
    $INCLUDE ${configDir}/sites/
  '';

  eapConf = ''
    eap {
      default_eap_type = ttls
      timer_expire = 60
      ignore_unknown_eap_types = no
      max_sessions = 256
      tls-config tls-common {
        private_key_file = ${tlsDir}/nix2twink.gay.key
        certificate_file = ${tlsDir}/nix2twink.gay.crt
        cipher_list = "ECDHE+AESGCM:ECDHE+CHACHA20:DHE+AESGCM:DHE+CHACHA20"
        tls_min_version = "1.2"
        # Fast reconnect: TLS session resumption lets returning clients
        # skip the full TTLS+PAP exchange on roam/reconnect (one round
        # trip instead of several). Cached sessions persist under the
        # state directory (radius-owned, 0750) and expire after 8 hours.
        cache {
          enable = yes
          lifetime = 8
          name = "nix2twink-eap"
          persist_dir = "${stateDir}/tlscache"
        }
      }
      ttls {
        tls = tls-common
        default_eap_type = md5
        copy_request_to_tunnel = no
        use_tunneled_reply = yes
        virtual_server = "inner-tunnel"
      }
    }
  '';

  filesConf = ''
    files {
      filename = ${usersFile}
    }
  '';

  sitesConf = ''
    server default {
      listen {
        type = auth
        ipaddr = ${listenAddress}
        port = 1812
      }
      listen {
        type = acct
        ipaddr = ${listenAddress}
        port = 1813
      }

      authorize {
        filter_username
        eap {
          ok = return
        }
        files
        if ((ok || updated) && User-Password && !control:Auth-Type) {
          update control {
            Auth-Type := PAP
          }
        }
        expiration
        logintime
        pap
      }

      authenticate {
        Auth-Type PAP {
          pap
        }
        eap
      }

      preacct { }

      accounting {
        ok
      }

      session { }

      post-auth {
        Post-Auth-Type REJECT {
          ok
        }
      }
    }

    server inner-tunnel {
      listen {
        ipaddr = 127.0.0.1
        port = 18120
        type = auth
      }

      authorize {
        filter_username
        update control {
          Proxy-To-Realm := LOCAL
        }
        eap {
          ok = return
        }
        files
        if ((ok || updated) && User-Password && !control:Auth-Type) {
          update control {
            Auth-Type := PAP
          }
        }
        expiration
        logintime
        pap
      }

      authenticate {
        Auth-Type PAP {
          pap
        }
        eap
      }

      session { }

      post-auth {
        Post-Auth-Type REJECT {
          ok
        }
      }
    }
  '';

  policyFilter = ''
    filter_username {
      if (&User-Name =~ / /) {
        reject
      }
      ok
    }
  '';

  # Module definitions from the package that our minimal config references.
  # The files module file is generated at runtime (users file path); the
  # users file itself is rendered from credential password files.
  packagedModules = [
    "always"
    "eap"
    "expiration"
    "files"
    "logintime"
    "pap"
  ];

  # Generated config as store files, installed into the state dir by
  # the freeradius preStart script (multi-line config text must not be
  # inlined into unit ExecStartPre commands).
  radiusdConfFile = pkgs.writeText "radiusd.conf" radiusdConf;
  eapConfFile = pkgs.writeText "eap" eapConf;
  filesConfFile = pkgs.writeText "files" filesConf;
  sitesConfFile = pkgs.writeText "default" sitesConf;
  policyFilterFile = pkgs.writeText "filter" policyFilter;
in
{
  options.lucy.services.radius = {
    enable = lib.mkEnableOption "FreeRADIUS with local accounts for Aruba WPA-Enterprise";
  };

  config = lib.mkIf cfg.enable {
    sops.templates."radius/clients.conf" = {
      content = ''
        client localhost {
          ipaddr = 127.0.0.1
          secret = ${config.sops.placeholder."radius/local-secret"}
        }
        client aruba-ap515 {
          ipaddr = 10.8.0.141
          secret = ${config.sops.placeholder."radius/ap515-secret"}
        }
        # Explicit lookups keep both placeholders registered even when the
        # template is consumed before secret declarations are merged.
        placeholder-check = "${config.sops.placeholder."radius/ap515-secret"}"
        placeholder-check-local = "${config.sops.placeholder."radius/local-secret"}"
      '';
      mode = "0440";
    };

    users.users.radius = {
      isSystemUser = true;
      group = "radius";
    };
    users.groups.radius = { };

    services.freeradius = {
      enable = true;
      inherit configDir;
    };

    # Fetch the public Let's Encrypt certificate from the Caddy installation
    # on gelbetasse over SSH. DNS-01 renewal happens there; this only copies
    # the renewed material in (same pattern as the XMPP certificate sync).
    systemd.services.radius-certificates = {
      description = "Sync Let's Encrypt certificate for RADIUS from gelbetasse";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        UMask = "0077";
      };
      path = with pkgs; [
        coreutils
        diffutils
        openssh
        openssl
      ];
      script = ''
        set -eu
        install -d -m 0750 -o radius -g radius ${tlsDir}
        tmp=$(mktemp -d ${tlsDir}/.certs.XXXXXXXX)
        trap 'rm -rf "$tmp"' EXIT
        base=${certBase}
        for ext in crt key; do
          runuser -u lucy -- ${pkgs.openssh}/bin/ssh \
            -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes \
            root@gelbetasse.org "cat $base.$ext" > "$tmp/nix2twink.gay.$ext"
        done
        openssl x509 -in "$tmp/nix2twink.gay.crt" -noout \
          -checkhost ${serverName} -checkend 86400 >/dev/null
        openssl x509 -in "$tmp/nix2twink.gay.crt" -pubkey -noout > "$tmp/cert.pub"
        openssl pkey -in "$tmp/nix2twink.gay.key" -pubout > "$tmp/key.pub"
        cmp -s "$tmp/cert.pub" "$tmp/key.pub"
        changed=0
        for ext in crt key; do
          dest="${tlsDir}/nix2twink.gay.$ext"
          if ! cmp -s "$tmp/nix2twink.gay.$ext" "$dest"; then
            install -m 0640 -o radius -g radius "$tmp/nix2twink.gay.$ext" "$dest.new"
            mv -f "$dest.new" "$dest"
            changed=1
          fi
        done
        if [ "$changed" = 1 ] && systemctl is-active --quiet freeradius.service; then
          systemctl --no-block restart freeradius.service
        fi
      '';
    };
    systemd.timers.radius-certificates = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = "12h";
      };
    };

    systemd.services.freeradius = {
      after = [ "radius-certificates.service" ];
      wants = [ "radius-certificates.service" ];
      # Replace the nixpkgs module's preStart (it runs `radiusd -C`
      # before any config exists) with our own generator script. As a
      # preStart script file NixOS references it as a single-line
      # ExecStartPre, so the unit stays valid (a multi-line `bash -c`
      # value would be parsed as bogus unit directives). (Plain
      # serviceConfig attrset on purpose: a mkMerge/mkOverride around
      # the whole attrset makes the module-system priority filter drop
      # every other key, including ExecStart and LoadCredential.)
      preStart = lib.mkForce ''
        set -euo pipefail
        install -d -o radius -g radius -m 0750 ${configDir}/mods ${configDir}/sites ${configDir}/policy.d ${stateDir}/tls ${stateDir}/log ${stateDir}/tlscache

        ${lib.concatMapStringsSep "\n" (
          name:
          "install -o radius -g radius -m 0640 ${pkgs.freeradius}/etc/raddb/mods-available/${name} ${configDir}/mods/${name}"
        ) packagedModules}

        install -o radius -g radius -m 0640 ${radiusdConfFile} ${configDir}/radiusd.conf
        install -o radius -g radius -m 0640 ${eapConfFile} ${configDir}/mods/eap
        install -o radius -g radius -m 0640 ${filesConfFile} ${configDir}/mods/files
        install -o radius -g radius -m 0640 ${sitesConfFile} ${configDir}/sites/default
        install -o radius -g radius -m 0640 ${policyFilterFile} ${configDir}/policy.d/filter

        # Let's Encrypt leaf + chain and key are staged by
        # radius-certificates.service. Fail loudly if missing.
        test -s ${tlsDir}/nix2twink.gay.crt
        test -s ${tlsDir}/nix2twink.gay.key
        openssl x509 -in ${tlsDir}/nix2twink.gay.crt -noout \
          -checkhost ${serverName} -checkend 86400 >/dev/null
        chown -R radius:radius ${tlsDir} ${stateDir}/log ${configDir}

        # Local accounts: render the FreeRADIUS users file from the
        # credential password files (cleartext, checked by PAP only
        # inside the EAP-TTLS tunnel). Escape for users-file quoting.
        install -d -o radius -g radius -m 0750 /run/radius
        tmp_users=$(mktemp /run/radius/.users.XXXXXXXX)
        for user in ${lib.concatStringsSep " " provisionedUsers}; do
          pw=$(cat "/run/credentials/freeradius.service/$user-password")
          test -n "$pw"
          pw=''${pw//\\/\\\\}
          pw=''${pw//\"/\\\"}
          printf '%s Cleartext-Password := "%s"\n' "$user" "$pw" >> "$tmp_users"
        done
        install -o radius -g radius -m 0400 "$tmp_users" ${usersFile}
        rm -f "$tmp_users"

        # AP secret only exists in credential files.
        install -o radius -g radius -m 0640 /run/credentials/freeradius.service/clients.conf \
          ${configDir}/clients.conf
        ${radiusd} -C -d ${configDir} -l stdout
      '';
      serviceConfig = {
        LoadCredential = [
          "lucy-password:/run/secrets/sso/users/lucy"
          "test-password:/run/secrets/sso/users/test"
          "clients.conf:/run/secrets/rendered/radius/clients.conf"
        ];
        RuntimeDirectory = "radius";
        StateDirectory = "freeradius";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = lib.mkForce true;
        ProtectSystem = lib.mkForce "strict";
        LimitCORE = 0;
      };
      path = with pkgs; [
        bash
        coreutils
        openssl
        gnused
        freeradius
      ];
    };
  };
}
