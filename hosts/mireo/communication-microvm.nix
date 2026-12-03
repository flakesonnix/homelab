# Communication microVM: ntfy + a fresh nix2twink.gay Matrix homeserver.
# The retired matrix-data.img is deliberately never mounted or reused.
{ config, pkgs, ... }: {
  sops.templates."communication/lldap-bind-password".content =
    config.sops.placeholder."lldap/admin-password";
  sops.secrets."matrix/turn_shared_secret" = { };
  sops.templates."communication/turn.yaml".content = builtins.toJSON {
    turn_shared_secret = config.sops.placeholder."matrix/turn_shared_secret";
  };
  imports = [
    (import ./mk-microvm.nix {
      name = "communication";
      ip = (import ./vm-ips.nix).matrix;
      # interface id must stay <=15 chars (Linux IFNAMSIZ)
      interfaceId = "vm-comm";
      mem = 2304; # NB: never exactly 2048 (QEMU hangs, microvm.nix#171)
      vcpu = 2;
      tcpPorts = [
        22
        80
        8008
      ];
      volumes = [
        {
          image = "matrix-nix2twink-data.img";
          mountPoint = "/data/matrix";
          size = 8192;
          user = "matrix-synapse";
          group = "matrix-synapse";
        }
        {
          image = "matrix-nix2twink-postgres.img";
          mountPoint = "/var/lib/postgresql";
          size = 4096;
          user = "postgres";
          group = "postgres";
        }
        {
          image = "ntfy-data.img";
          mountPoint = "/data/ntfy";
          size = 1024;
          user = "ntfy";
          group = "ntfy";
        }
      ];
      shares = [
        {
          tag = "communication-rendered-secrets";
          source = "/run/secrets/rendered/communication";
          mountPoint = "/run/secrets/communication";
          readOnly = true;
        }
      ];
      tmpfiles = [
        "d /data/ntfy 0750 ntfy ntfy - -"
      ];
      config = {
        imports = [
          (import ../../modules/nixos/ntfy.nix)
          (import ../../modules/nixos/matrix.nix)
        ];
        lucy.services.matrix = {
          enable = true;
          serverName = "nix2twink.gay";
        };
        services.matrix-synapse = {
          plugins = [ pkgs.matrix-synapse-plugins.matrix-synapse-ldap3 ];
          extraConfigFiles = [ "/run/credentials/matrix-synapse.service/turn.yaml" ];
          settings = {
            # Public coturn on gelbetasse; Caddy terminates TURN TLS on :443.
            turn_uris = [
              "turn:turn.nix2twink.gay:3478?transport=udp"
              "turn:turn.nix2twink.gay:3478?transport=tcp"
              "turns:turn.nix2twink.gay:443?transport=tcp"
            ];
            turn_user_lifetime = "1h";
            turn_allow_guests = false;
            # Only directory passwords; no local-password fallback or SSO.
            password_config.localdb_enabled = false;
            modules = [
              {
                module = "ldap_auth_provider.LdapAuthProviderModule";
                config = {
                  enabled = true;
                  mode = "search";
                  uri = "ldap://${(import ./vm-ips.nix).lldap}:3890";
                  start_tls = false;
                  base = "ou=people,dc=home,dc=arpa";
                  bind_dn = "uid=admin,ou=people,dc=home,dc=arpa";
                  bind_password_file = "/run/credentials/matrix-synapse.service/ldap-bind-password";
                  filter = "(memberOf=cn=users,ou=groups,dc=home,dc=arpa)";
                  attributes = {
                    uid = "uid";
                    mail = "mail";
                    name = "displayName";
                  };
                };
              }
            ];
          };
        };
        systemd.services.matrix-synapse.serviceConfig.LoadCredential = [
          "ldap-bind-password:/run/secrets/communication/lldap-bind-password"
          "turn.yaml:/run/secrets/communication/turn.yaml"
        ];
        lucy.services.ntfy = {
          enable = true;
          dataDir = "/data/ntfy";
        };
        # Add pci-setup script to satisfy ConditionPathExists in microvm-pci-devices@.service
        systemd.services."pci-setup-communication" = {
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/bin/true";
          };
        };
      };
    })
  ];
}
