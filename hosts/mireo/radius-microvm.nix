# FreeRADIUS microVM for the Aruba AP 515 (10.8.0.141).
# EAP-TTLS/PAP against local accounts provisioned from the staged
# sso/users/* password files (sops keys lldap/users/<id>).
#
# Secrets are rendered/decrypted on the HOST (the sops template below;
# the per-user password files are declared in
# data/hosts/mireo/services.nix) and shared into the guest read-only;
# radius-secrets-setup stages them into guest tmpfs for the freeradius
# credentials. Guests never decrypt sops themselves (no age key in the
# microVM).
{ config, ... }:
let
  vmIps = import ./vm-ips.nix;
in
{
  # RADIUS clients file (AP + localhost secrets) rendered on the host.
  sops.secrets."radius/local-secret" = { };
  sops.secrets."radius/ap515-secret" = { };
  sops.templates."radius/clients.conf" = {
    path = "/run/secrets/rendered/radius/clients.conf";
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

  imports = [
    (import ./mk-microvm.nix {
      name = "radius";
      ip = vmIps.radius;
      mem = 256; # measured ~95M used of 384 (2026-12-14)
      vcpu = 1;
      udpPorts = [
        1812
        1813
      ];
      shares = [
        {
          tag = "radius-rendered";
          source = "/run/secrets/rendered/radius";
          mountPoint = "/run/secrets-src/radius";
          readOnly = true;
        }
        {
          tag = "sso-users";
          source = "/run/secrets/sso/users";
          mountPoint = "/run/secrets/sso/users";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          ../../modules/nixos/radius-ldap.nix
        ];
        lucy.services.radius.enable = true;

        # Stage host-shared secrets into guest tmpfs (the freeradius
        # service user reads its credentials from here, never from the
        # virtiofs shares directly).
        systemd.services.radius-secrets-setup = {
          description = "Stage RADIUS secrets from virtiofs shares into tmpfs";
          before = [ "freeradius.service" ];
          requiredBy = [ "freeradius.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            install -d -o radius -g radius -m 0750 /run/radius-secrets
            install -o radius -g radius -m 0400 /run/secrets-src/radius/clients.conf /run/radius-secrets/clients.conf
            install -o radius -g radius -m 0400 /run/secrets/sso/users/lucy /run/radius-secrets/lucy-password
            install -o radius -g radius -m 0400 /run/secrets/sso/users/test /run/radius-secrets/test-password
          '';
        };
      };
    })
  ];
}
