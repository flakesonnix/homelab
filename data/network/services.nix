# Service network definitions: ports, visibility, and dependencies.
# This is the single source of truth for firewall rules and
# reverse proxy configuration.
{ lib }:
let
  inherit (lib) types mkOption;
in
{
  services = {
    # Retained ONLY as POSIX/SSSD directory for smolkitten (no app auth).
    lldap = {
      name = "lldap";
      ip = "10.8.0.12";
      ports = [ 3890 ];
      public = false;
      vpnOnly = false;
      dependencies = [ ];
      dataDirs = [ ];
      databases = [ ];
      sopsSecrets = [ "lldap/admin-password" ];
    };

    pocket-id = {
      name = "pocket-id";
      ip = "10.8.0.13";
      ports = [ 1411 ];
      public = false;
      vpnOnly = false;
      dependencies = [ ];
      dataDirs = [ ];
      databases = [ ];
      sopsSecrets = [ "pocket-id/static-api-key" ];
    };

    postgres = {
      name = "postgres";
      ip = "10.8.0.28";
      ports = [ 5432 ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    nextcloud = {
      name = "nextcloud";
      ip = "10.8.0.14";
      ports = [ 443 ];
      public = true;
      vpnOnly = false;
      dependencies = [
        "postgres"
        "pocket-id"
      ];
      dataDirs = [
        {
          path = "/data/nextcloud";
          owner = "nextcloud";
          group = "nextcloud";
        }
      ];
      databases = [
        {
          name = "nextcloud";
          owner = "nextcloud";
          passwordSecret = "database/nextcloud";
        }
      ];
      sopsSecrets = [ "database/nextcloud" ];
    };

    woodpecker = {
      name = "woodpecker";
      ip = "10.8.0.17";
      ports = [ 80 ];
      public = false;
      vpnOnly = true;
      dependencies = [ "postgres" ];
      dataDirs = [
        {
          path = "/data/woodpecker";
          owner = "woodpecker";
          group = "woodpecker";
        }
      ];
      databases = [
        {
          name = "woodpecker";
          owner = "woodpecker";
          passwordSecret = "database/woodpecker";
        }
      ];
      sopsSecrets = [
        "database/woodpecker"
        "devops/woodpecker-secret"
      ];
    };

    hydra = {
      name = "hydra";
      ip = "10.8.0.18";
      ports = [ 443 ];
      public = false;
      vpnOnly = true;
      dependencies = [ "postgres" ];
      dataDirs = [
        {
          path = "/data/hydra";
          owner = "hydra";
          group = "hydra";
        }
      ];
      databases = [
        {
          name = "hydra";
          owner = "hydra";
          passwordSecret = "database/hydra";
        }
      ];
      sopsSecrets = [ "database/hydra" ];
    };

    registry = {
      name = "registry";
      ip = "10.8.0.19";
      ports = [ 5000 ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/registry";
          owner = "registry";
          group = "registry";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    attic = {
      name = "attic";
      ip = "10.8.0.20";
      ports = [ 80 ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/attic";
          owner = "attic";
          group = "attic";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    immich = {
      name = "immich";
      ip = "10.8.0.21";
      ports = [ 2283 ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/immich/media";
          owner = "immich";
          group = "immich";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    paperless = {
      name = "paperless";
      ip = "10.8.0.22";
      ports = [ 28981 ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/paperless";
          owner = "paperless";
          group = "paperless";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    matrix = {
      name = "matrix";
      ip = "10.8.0.23";
      ports = [
        443
        8448
      ];
      public = true;
      vpnOnly = false;
      dependencies = [ "postgres" ];
      dataDirs = [
        {
          path = "/data/matrix";
          owner = "matrix";
          group = "matrix";
        }
      ];
      databases = [
        {
          name = "matrix";
          owner = "matrix";
          passwordSecret = "database/matrix";
        }
      ];
      sopsSecrets = [ "matrix/registration_shared_secret" ];
    };

    ntfy = {
      name = "ntfy";
      ip = "10.8.0.24";
      ports = [ 443 ];
      public = true;
      vpnOnly = false;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/ntfy";
          owner = "ntfy";
          group = "ntfy";
        }
      ];
      databases = [ ];
      sopsSecrets = [ "ntfy/admin-token" ];
    };

    rustdesk = {
      name = "rustdesk";
      ip = "10.8.0.25";
      ports = [
        21115
        21116
        21118
        21119
        21121
        21122
        21123
        21124
      ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/rustdesk";
          owner = "rustdesk";
          group = "rustdesk";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };

    syncthing = {
      name = "syncthing";
      ip = "10.8.0.26";
      ports = [
        8384
        22000
      ];
      public = false;
      vpnOnly = true;
      dependencies = [ ];
      dataDirs = [
        {
          path = "/data/syncthing";
          owner = "syncthing";
          group = "syncthing";
        }
      ];
      databases = [ ];
      sopsSecrets = [ ];
    };
  };
}
