# Management microVM: NetBox (IPAM/DCIM) + LibreNMS (monitoring)
# Each app serves its own Caddy vhost inside the VM; mireo's Caddy proxies
# the HTTPS entry points to guest port 80.
# Postgres/Redis/MySQL live locally in this VM — no dependency on the still
# deactivated dedicated postgres VM. API tokens for the reconcile units come
# from host sops (management/*) through the read-only virtiofs share.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  reservations = map (entry: lib.splitString "," entry) config.services.dnsmasq.settings.dhcp-host;
  enabledVms = lib.filterAttrs (_: vm: vm.autostart) config.microvm.vms;
  vmDevice =
    name: vm:
    let
      interfaces = vm.config.config.microvm.interfaces;
      inherit (builtins.head interfaces) mac;
      reservation = lib.findFirst (entry: builtins.head entry == mac) null reservations;
    in
    if interfaces == [ ] || reservation == null then
      lib.warn "LibreNMS: no DHCP reservation for enabled VM ${name}; skipping" [ ]
    else
      [
        {
          hostname = builtins.elemAt reservation 1;
          display_template = name;
        }
      ];
  monitoredDevices = [
    {
      hostname = "10.8.0.1";
      display_template = "mireo";
    }
  ]
  ++ lib.concatLists (lib.mapAttrsToList vmDevice enabledVms);
in
{
  # Native LDAP login needs the LLDAP bind password inside the guest. The
  # existing read-only /run/secrets/management share covers this path.
  sops.templates."management/lldap-bind-password" = {
    content = config.sops.placeholder."lldap/admin-password";
  };
  imports = [
    ./netbox-dhcp.nix
    (import ./mk-microvm.nix {
      name = "management";
      # NetBox and LibreNMS share one VM / one address; .16 stays reserved.
      ip = (import ./vm-ips.nix).netbox;
      # Never exactly 2048 MB (QEMU hangs, microvm.nix#171).
      mem = 2304;
      vcpu = 2;
      tcpPorts = [
        22
        80
        8000
      ];
      volumes = [
        {
          image = "netbox-data.img";
          mountPoint = "/var/lib/netbox";
          size = 2048;
          user = "netbox";
          group = "netbox";
        }
        {
          # Postgres lives outside /var/lib/netbox; without its own volume the
          # NetBox DB is lost on every VM restart (and the version marker then
          # suppresses migrations, leaving a broken app).
          image = "postgres-data.img";
          mountPoint = "/var/lib/postgresql";
          size = 2048;
          user = "postgres";
          group = "postgres";
        }
        {
          image = "librenms-data.img";
          mountPoint = "/var/lib/librenms";
          size = 2048;
          user = "librenms";
          group = "librenms";
        }
        {
          image = "librenms-mysql.img";
          mountPoint = "/var/lib/mysql";
          size = 2048;
          user = "mysql";
          group = "mysql";
        }
      ];
      shares = [
        {
          tag = "management-secrets";
          source = "/run/secrets/management";
          mountPoint = "/run/secrets/management";
          readOnly = true;
        }
        {
          # sops templates render under /run/secrets/rendered/<name>; share
          # that path separately so the LDAP bind password reaches the guest.
          tag = "management-rendered-secrets";
          source = "/run/secrets/rendered/management";
          mountPoint = "/run/secrets/management-rendered";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          (import ./ldap-web-guard.nix [
            80
            8000
          ])
          # Only the Nix -> app reconcile units; the apps themselves are
          # provided by nixpkgs' services.netbox / services.librenms below.
          (import ../../modules/nixos/netbox.nix)
          (import ../../modules/nixos/librenms.nix)
          ({ config, ... }: {
            services.caddy.virtualHosts."http://librenms.home.arpa".extraConfig = ''
              root * ${config.services.librenms.finalPackage}/html
              file_server
              php_fastcgi unix//run/phpfpm/librenms.sock {
                # Only mireo can reach the guest web port; its public vhost
                # always terminates HTTPS before proxying to this HTTP vhost.
                env HTTPS on
              }
            '';
          })
        ];

        lucy.services.netbox = {
          enable = true;
          dataDir = "/var/lib/netbox";
        };
        lucy.services.librenms = {
          enable = true;
          dataDir = "/var/lib/librenms";
        };
        environment.etc."librenms-managed-devices.json".text = builtins.toJSON monitoredDevices;

        # LibreNMS' NixOS module asserts a configured time zone.
        time.timeZone = "Europe/Berlin";

        services.netbox = {
          enable = true;
          # The module's stateVersion-based default selects netbox_4_5, which
          # was removed from this nixpkgs (throws). Pin the maintained release.
          # NetBox appends a local-password backend unconditionally. Remove
          # that fallback; LDAP retains ObjectPermissionMixin itself.
          package = pkgs.netbox.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ../../patches/netbox-ldap-only.patch ];
          });
          settings = {
            ALLOWED_HOSTS = [
              "netbox.home.arpa"
              "netbox-ldap.home.arpa"
              "10.8.0.15"
            ];
            CSRF_TRUSTED_ORIGINS = [
              "https://netbox.home.arpa"
              "https://netbox-ldap.home.arpa"
            ];
            CSRF_COOKIE_SECURE = true;
            SESSION_COOKIE_SECURE = true;
            REMOTE_AUTH_ENABLED = false; # no trusted-header login
            REMOTE_AUTH_AUTO_CREATE_USER = true;
            # The package patch suppresses NetBox's local ModelBackend. There is
            # no RemoteUserBackend: caller-supplied headers cannot log in.
            REMOTE_AUTH_BACKEND = [ "netbox.authentication.LDAPBackend" ];
          };
          ldapConfigFile = pkgs.writeText "netbox-ldap-config.py" ''
            import ldap
            from django_auth_ldap.config import LDAPSearch, GroupOfNamesType

            AUTH_LDAP_SERVER_URI = "ldap://10.8.0.12:3890"
            AUTH_LDAP_BIND_DN = "uid=admin,ou=people,dc=home,dc=arpa"
            with open("/run/netbox/ldap-bind-password", encoding="utf-8") as f:
                AUTH_LDAP_BIND_PASSWORD = f.read().strip()
            AUTH_LDAP_USER_SEARCH = LDAPSearch(
                "ou=people,dc=home,dc=arpa", ldap.SCOPE_SUBTREE, "(uid=%(user)s)"
            )
            AUTH_LDAP_GROUP_SEARCH = LDAPSearch(
                "ou=groups,dc=home,dc=arpa", ldap.SCOPE_SUBTREE, "(objectClass=groupOfNames)"
            )
            AUTH_LDAP_GROUP_TYPE = GroupOfNamesType()
            # Only directory members of `users` may authenticate at all;
            # otherwise django-auth-ldap returns an inactive user for any
            # bound DN, which the UI then treats inconsistently.
            AUTH_LDAP_REQUIRE_GROUP = "cn=users,ou=groups,dc=home,dc=arpa"
            AUTH_LDAP_USER_FLAGS_BY_GROUP = {
                "is_active": "cn=users,ou=groups,dc=home,dc=arpa",
                "is_staff": "cn=admins,ou=groups,dc=home,dc=arpa",
                "is_superuser": "cn=admins,ou=groups,dc=home,dc=arpa",
            }
            AUTH_LDAP_USER_ATTR_MAP = {
                "first_name": "givenName", "last_name": "sn", "email": "mail",
            }
            AUTH_LDAP_MIRROR_GROUPS = True
            AUTH_LDAP_FIND_GROUP_PERMS = True
          '';
          # Caddy-only homelab: no nginx. Serve gunicorn on the LAN so the
          # single Caddy on mireo can proxy straight to it.
          bind = "0.0.0.0:8000";
        };

        # The virtiofs share is root-only (0400); stage the bind password into
        # per-service tmpfs so netbox/php-fpm (own users) can read it.
        systemd.services.management-secrets-setup = {
          description = "Stage management secrets for NetBox/LibreNMS";
          wantedBy = [ "multi-user.target" ];
          before = [
            "netbox.service"
            "librenms-setup.service"
            "phpfpm-librenms.service"
          ];
          requiredBy = [
            "netbox.service"
            "librenms-setup.service"
            "phpfpm-librenms.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            install -D -o netbox -g netbox -m0400 \
              /run/secrets/management-rendered/lldap-bind-password \
              /run/netbox/ldap-bind-password
            install -D -o librenms -g librenms -m0400 \
              /run/secrets/management-rendered/lldap-bind-password \
              /run/librenms/ldap-bind-password
          '';
        };

        # Fresh librenms-mysql.img can be empty while the version marker in
        # /var/lib/librenms still says "already migrated" -> missing tables
        # like `cache` and 500s. Force setup to re-run migrations.
        systemd.services.librenms-migrate-repair = {
          description = "Re-run LibreNMS migrations if its DB lost tables";
          wantedBy = [ "multi-user.target" ];
          before = [ "librenms-setup.service" ];
          requiredBy = [ "librenms-setup.service" ];
          after = [ "mysql.service" ];
          wants = [ "mysql.service" ];
          path = [ pkgs.mariadb ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            if ! mysql --socket=/run/mysqld/mysqld.sock -u root -N \
              -e "select 1 from librenms.cache limit 1" >/dev/null 2>&1; then
              echo "librenms-migrate-repair: cache table missing, forcing migrations"
              # setup expects the file to exist (plain `cat`), so write a
              # sentinel that differs from the package version instead.
              printf 'force-migrate\n' > /var/lib/librenms/version
            fi
          '';
        };

        # The new persistent postgres volume can be empty while the old
        # /var/lib/netbox/version marker still says "already migrated" —
        # NetBox then serves 500s like `relation "users_token" does not
        # exist`. Drop that marker when core tables are missing so the
        # module's normal preStart runs migrations again.
        systemd.services.netbox-migrate-repair = {
          description = "Re-run NetBox migrations if the database lost its tables";
          wantedBy = [ "multi-user.target" ];
          before = [ "netbox.service" ];
          requiredBy = [ "netbox.service" ];
          after = [ "postgresql.service" ];
          wants = [ "postgresql.service" ];
          path = [
            pkgs.postgresql
            pkgs.util-linux
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            if ! runuser -u netbox -- psql -d netbox -tAc \
              "select to_regclass('public.users_token')" | grep -q users_token; then
              echo "netbox-migrate-repair: core tables missing, forcing migrations"
              rm -f /var/lib/netbox/version
            fi
          '';
        };

        services.librenms = {
          enable = true;
          hostname = "librenms.home.arpa";
          # Local MariaDB with unix-socket auth: no DB password secret needed.
          database = {
            createLocally = true;
            socket = "/run/mysqld/mysqld.sock";
          };
          # LibreNMS supports only one auth mechanism at a time. Use direct
          # LDAP against LLDAP as the only login here; the group
          # `admins` becomes admin, everyone else a regular user.
          settings = {
            auth_mechanism = "ldap";
            auth_ldap_server = "10.8.0.12";
            auth_ldap_port = 3890;
            auth_ldap_prefix = "uid=";
            auth_ldap_suffix = ",ou=people,dc=home,dc=arpa";
            auth_ldap_binddn = "uid=admin,ou=people,dc=home,dc=arpa";
            auth_ldap_userdn = true;
            auth_ldap_groupbase = "ou=groups,dc=home,dc=arpa";
            auth_ldap_groupmemberattr = "member";
            auth_ldap_groups = {
              admins.roles = [ "admin" ];
            };
          };
          extraConfig = ''
            $config['auth_ldap_bindpassword'] = trim(
                file_get_contents('/run/librenms/ldap-bind-password')
            );
          '';
          # nixpkgs hardcodes nginx for LibreNMS; disable it and let Caddy
          # talk to the PHP-FPM pool directly (same socket, one web server).
          poolConfig = {
            # Overriding this option replaces the module default — keep the
            # process-manager settings, otherwise php-fpm fails to start.
            "pm" = "dynamic";
            "pm.max_children" = 32;
            "pm.start_servers" = 2;
            "pm.min_spare_servers" = 2;
            "pm.max_spare_servers" = 4;
            "pm.max_requests" = 500;
            "listen.owner" = "caddy";
            "listen.group" = "caddy";
          };
        };
        services.nginx.enable = lib.mkForce false;
        # The nixpkgs LibreNMS setup derives APP_URL from this flag even when
        # nginx is disabled. Public TLS terminates at mireo's Caddy instead.
        services.nginx.virtualHosts."librenms.home.arpa".forceSSL = lib.mkForce true;
        # Caddy serves NetBox's collected static files (nginx used to do this
        # before we went Caddy-only). It needs group access to STATIC_ROOT.
        users.users.caddy.extraGroups = [ "netbox" ];
        services.caddy = {
          enable = true;
          virtualHosts."http://netbox.home.arpa".extraConfig = ''
            handle /static/* {
              # Request path already starts with /static, so the Caddy root
              # is the NetBox data dir (not STATIC_ROOT itself).
              root * /var/lib/netbox
              file_server
            }
            handle {
              reverse_proxy 127.0.0.1:8000 {
                header_up X-Forwarded-Proto https
              }
            }
          '';
        };

        # Satisfy ConditionPathExists in microvm-pci-devices@.service.
        systemd.services."pci-setup-management" = {
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/bin/true";
          };
        };
      };
    })
  ];
}
