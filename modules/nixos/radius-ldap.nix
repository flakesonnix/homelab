# WPA-Enterprise via EAP-TTLS/PAP against LLDAP, in a self-contained configDir.
#
# LLDAP stores hashed passwords, so FreeRADIUS cannot retrieve a cleartext
# password for PAP.  It therefore binds to LDAP as the authenticating user
# (Auth-Type LDAP, bind-as-user).  That only works inside an encrypted EAP
# tunnel: TTLS/PAP, never PEAP/MSCHAPv2 and never plain PAP.
#
# All state (config + TLS material) lives under /var/lib/freeradius, generated
# at runtime.  Clients must trust radius-CA.pem and expect
# radius.nix2twink.gay.  The AP secret and LDAP bind password arrive via sops
# templates/systemd credentials, never through the Nix store.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lucy.services.radiusLdap;
  stateDir = "/var/lib/freeradius";
  configDir = "${stateDir}/raddb";
  ldapServer = "ldap://10.8.0.12:3890";
  ldapBase = "dc=home,dc=arpa";
  serverName = "radius.nix2twink.gay";
  radiusd = "${pkgs.freeradius}/bin/radiusd";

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
    allow_core_dumps = no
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
      $INCLUDE ${configDir}/mods/eap
      $INCLUDE ${configDir}/mods/ldap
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
        private_key_file = ${stateDir}/tls/server.key
        certificate_file = ${stateDir}/tls/server.pem
        ca_file = ${stateDir}/tls/ca.pem
        ca_path = ${stateDir}/tls
        cipher_list = "DEFAULT"
        tls_min_version = "1.2"
      }
      ttls {
        tls = tls-common
        default_eap_type = md5
        copy_request_to_tunnel = no
        use_tunneled_reply = no
        virtual_server = "inner-tunnel"
      }
    }
  '';

  ldapConf = ''
    ldap {
      server = "${ldapServer}"
      identity = "uid=admin,ou=people,${ldapBase}"
      password = "REPLACED_AT_START"
      base_dn = "${ldapBase}"
      user_dn = "LDAP-UserDn"
      user {
        base_dn = "${ldapBase}"
        filter = "(&(uid=%{%{Stripped-User-Name}:-%{User-Name}})(memberOf=cn=users,ou=groups,${ldapBase}))"
      }
    }
  '';

  sitesConf = ''
    server default {
      listen {
        type = auth
        ipaddr = *
        port = 1812
      }
      listen {
        type = acct
        ipaddr = *
        port = 1813
      }

      authorize {
        filter_username
        eap {
          ok = return
        }
        ldap
        if ((ok || updated) && User-Password && !control:Auth-Type) {
          update control {
            Auth-Type := LDAP
          }
        }
        expiration
        logintime
        pap
      }

      authenticate {
        Auth-Type LDAP {
          ldap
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
        ldap
        if ((ok || updated) && User-Password && !control:Auth-Type) {
          update control {
            Auth-Type := LDAP
          }
        }
        expiration
        logintime
        pap
      }

      authenticate {
        Auth-Type LDAP {
          ldap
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
  # The LDAP module file is generated at runtime (bind password injected).
  packagedModules = [
    "eap"
    "expiration"
    "logintime"
    "pap"
  ];
in
{
  options.lucy.services.radiusLdap = {
    enable = lib.mkEnableOption "FreeRADIUS with LLDAP for Aruba WPA-Enterprise";
  };

  config = lib.mkIf cfg.enable {
    sops.templates."radius/ldap-bind-password".content = config.sops.placeholder."lldap/admin-password";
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
      configDir = configDir;
    };

    systemd.services.freeradius = {
      serviceConfig = lib.mkMerge [
        {
          LoadCredential = [
            "ldap-bind-password:/run/secrets/rendered/radius/ldap-bind-password"
            "clients.conf:/run/secrets/rendered/radius/clients.conf"
          ];
          RuntimeDirectory = "radius";
          StateDirectory = "freeradius";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
        }
        (lib.mkOverride 90 {
          ExecStartPre =
            let
              body = ''
                set -eu
                install -d -o radius -g radius -m 0750 ${configDir}/mods ${configDir}/sites ${configDir}/policy.d ${stateDir}/tls ${stateDir}/log

                ${lib.concatMapStringsSep "\n" (
                  name:
                  "install -o radius -g radius -m 0640 ${pkgs.freeradius}/etc/raddb/mods-available/${name} ${configDir}/mods/${name}"
                ) packagedModules}

                install -o radius -g radius -m 0640 ${radiusdConf} ${configDir}/radiusd.conf
                install -o radius -g radius -m 0640 ${eapConf} ${configDir}/mods/eap
                install -o radius -g radius -m 0640 ${sitesConf} ${configDir}/sites/default
                install -o radius -g radius -m 0640 ${policyFilter} ${configDir}/policy.d/filter

                # Dedicated CA + server certificate, generated on first boot.
                # The CA is exported for client trust; keys stay radius-only.
                if [ ! -s ${stateDir}/tls/ca.pem ] || [ ! -s ${stateDir}/tls/server.pem ]; then
                  openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -sha256 \
                    -keyout ${stateDir}/tls/ca.key -out ${stateDir}/tls/ca.pem \
                    -subj "/CN=${serverName} CA" -addext "basicConstraints=critical,CA:TRUE"
                  openssl req -newkey rsa:3072 -nodes -sha256 \
                    -keyout ${stateDir}/tls/server.key -out ${stateDir}/tls/server.csr \
                    -subj "/CN=${serverName}"
                  printf 'subjectAltName=DNS:${serverName}\nextendedKeyUsage=serverAuth\n' \
                    > ${stateDir}/tls/server.ext
                  openssl x509 -req -in ${stateDir}/tls/server.csr \
                    -CA ${stateDir}/tls/ca.pem -CAkey ${stateDir}/tls/ca.key \
                    -CAcreateserial -out ${stateDir}/tls/server.pem -days 3650 -sha256 \
                    -extfile ${stateDir}/tls/server.ext
                  chmod 0644 ${stateDir}/tls/ca.pem
                  chmod 0640 ${stateDir}/tls/server.pem
                  chmod 0600 ${stateDir}/tls/ca.key ${stateDir}/tls/server.key
                fi
                chown -R radius:radius ${stateDir}/tls ${stateDir}/log ${configDir}

                # Bind password and AP secret only exist in credential files.
                ldap_pw=$(cat /run/credentials/freeradius.service/ldap-bind-password)
                install -o radius -g radius -m 0640 ${pkgs.writeText "ldap-template" ldapConf} \
                  ${configDir}/mods/ldap
                sed -i "s|REPLACED_AT_START|$ldap_pw|" ${configDir}/mods/ldap
                install -o radius -g radius -m 0640 /run/credentials/freeradius.service/clients.conf \
                  ${configDir}/clients.conf
                ${radiusd} -C -d ${configDir} -l stdout
              '';
            in
            "${pkgs.bash}/bin/bash -c ${lib.escapeShellArg body}";
        })
      ];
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
