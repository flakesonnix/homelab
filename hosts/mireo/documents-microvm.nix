# Documents microVM: Paperless-ngx, behind mireo's HTTPS/SSO gateway.
# SQLite, search index and documents survive guest restarts on one local volume.
{ ... }: {
  imports = [
    (import ./mk-microvm.nix {
      name = "documents";
      ip = (import ./vm-ips.nix).paperless;
      mem = 1536; # RAM audit 4 (2026-12-23): guest used 831M of 1714M; NB: never exactly 2048 (QEMU hangs, microvm.nix#171)
      vcpu = 2;
      tcpPorts = [
        22
        28981
      ];
      volumes = [
        {
          image = "paperless-data.img";
          mountPoint = "/data/paperless";
          size = 16384;
          user = "paperless";
          group = "paperless";
        }
      ];
      # No secret share: NixOS generates a persistent signing key in dataDir;
      # SSO/Pocket ID credentials stay on mireo, never in the guest or the Nix store.
      config = {
        imports = [
          ../../modules/nixos/paperless.nix
          (import ./ldap-web-guard.nix [ 28981 ])
          ({ config, ... }: {
            # Provision SSO administrators without local passwords.
            # Run after migrations, before the first proxied request can create
            # an unprivileged account with the same name.
            systemd.services.paperless-admin-setup = {
              description = "Provision Paperless SSO administrator";
              wantedBy = [ "multi-user.target" ];
              requires = [ "paperless-scheduler.service" ];
              after = [ "paperless-scheduler.service" ];
              before = [ "paperless-web.service" ];
              requiredBy = [ "paperless-web.service" ];
              path = [ config.services.paperless.manage ];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = "paperless";
                Group = "paperless";
                UMask = "0077";
              };
              script = ''
                paperless-manage shell <<'PY'
                from django.contrib.auth import get_user_model

                for username in ("lucy", "natasha"):
                    user, created = get_user_model().objects.get_or_create(username=username)
                    if created or not user.password:
                        user.set_unusable_password()
                    user.is_active = True
                    user.is_staff = True
                    user.is_superuser = True
                    user.save()
                PY
              '';
            };
          })
        ];
        lucy.services.paperless = {
          enable = true;
          dataDir = "/data/paperless";
        };
        time.timeZone = "Europe/Berlin";
        services.paperless = {
          domain = "paperless.home.arpa";
          settings = {
            PAPERLESS_ENABLE_HTTP_REMOTE_USER = true;
            PAPERLESS_ENABLE_HTTP_REMOTE_USER_API = true;
            PAPERLESS_DISABLE_REGULAR_LOGIN = true;
            PAPERLESS_PROXY_SSL_HEADER = [
              "HTTP_X_FORWARDED_PROTO"
              "https"
            ];
          };
        };
        # Add pci-setup script to satisfy ConditionPathExists in microvm-pci-devices@.service
        systemd.services."pci-setup-documents" = {
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/bin/true";
          };
        };
      };
    })
  ];
}
