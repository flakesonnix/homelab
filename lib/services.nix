{
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  inherit (import ./types.nix { inherit lib; })
    checked
    dbSpec
    dbResult
    reverseProxySpec
    reconcilerSpec
    oidcClientSpec
    firewallRuleSpec
    dataDirectorySpec
    serviceDefSpec
    siteSpec
    deviceSpec
    ;
in
rec {
  # ── mkPostgresDatabase ──────────────────────────────────
  # Generates a complete PostgreSQL database setup from a spec:
  # database + user + password secret + pg_hba entry.
  mkPostgresDatabase =
    spec:
    let
      s = checked dbSpec spec;
    in
    s
    // {
      inherit (s) passwordSecret;
      ensureDatabases = [
        {
          inherit (s) name owner port;
        }
      ];
      ensureUsers = [
        {
          name = s.owner;
          ensurePermissions = {
            "DATABASE ${s.name}" = "ALL";
          };
          passwordFile = "/run/secrets/${s.passwordSecret}";
        }
      ];
    };

  # mkPostgresDatabaseList generates multiple databases from a list.
  mkPostgresDatabases = specs: map mkPostgresDatabase specs;

  # ── mkServiceUser ───────────────────────────────────────
  # Creates a system user + group for a service.
  mkServiceUser = { name, ... }: {
    users.users.${name} = {
      isSystemUser = true;
      group = name;
    };
    users.groups.${name} = { };
  };

  # ── mkDataDirectory ─────────────────────────────────────
  # Creates a data directory with proper permissions and tmpfiles.
  mkDataDirectory =
    spec:
    let
      s = checked dataDirectorySpec spec;
    in
    {
      fileSystems.${s.path} = lib.mkForce (
        if s.path == "/data" then
          null
        else
          {
            device = "tmpfs";
            fsType = "tmpfs";
            options = [
              "defaults"
              "size=100%"
              "mode=0750"
            ];
          }
      );
      systemd.tmpfiles.rules = [
        "d ${s.path} ${s.mode} ${s.owner} ${s.group} - -"
      ];
    };

  # ── mkReverseProxy ──────────────────────────────────────
  # Generates nginx virtualHost + TLS + ACME configuration
  # for a reverse proxy target.
  mkReverseProxy =
    spec:
    let
      s = checked reverseProxySpec spec;
    in
    {
      services.nginx.virtualHosts.${s.host} = {
        enableACME = s.tls;
        forceSSL = s.tls;
        basicAuth = null;
        locations."/".proxyPass = s.upstream;
        locations."/".proxyWebsockets = true;
        inherit (s) extraConfig;
      };
      security.acme.certs.${s.host} = lib.mkIf s.tls {
        acceptTerms = true;
        email = null;
      };
    };

  # ── mkFirewallRule ──────────────────────────────────────
  # Generates firewall rules for a service.
  mkFirewallRule =
    spec:
    let
      s = checked firewallRuleSpec spec;
    in
    {
      networking.firewall.allowedTCPPorts = lib.optionals (
        s.protocol == "tcp" || s.protocol == "both"
      ) s.ports;
      networking.firewall.allowedUDPPorts = lib.optionals (
        s.protocol == "udp" || s.protocol == "both"
      ) s.ports;
    };

  # ── mkOIDCClient ────────────────────────────────────────
  # Generates Keycloak OIDC client configuration reference.
  mkOIDCClient =
    spec:
    let
      s = checked oidcClientSpec spec;
    in
    {
      inherit (s)
        name
        clientId
        clientSecretSecret
        redirectUri
        scopes
        issuer
        ;
    };

  # ── mkBackupPolicy ──────────────────────────────────────
  # Generates backup configuration for a service.
  mkBackupPolicy =
    {
      name,
      paths,
      databases ? [ ],
      schedule ? "daily",
    }:
    {
      services.restic.backups.${name} = {
        enable = true;
        inherit paths;
        repository = "/data/backups/${name}";
        passwordFile = "/run/secrets/backup/${name}";
        machineId = "mireo";
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
        };
      };
    };

  # ── mkPrometheusExporter ────────────────────────────────
  # Generates node_exporter configuration.
  mkPrometheusExporter = enable: {
    services.prometheus = {
      inherit enable;
      port = 9100;
      scrapeConfigs = [ ];
    };
  };

  # ── mkSopsSecret ──────────────────────────────────
  # Generates a sops.secrets reference for the data/hosts/mireo
  # services.nix file.
  mkSopsSecret = name: {
    sops = {
      secrets."${name}" = { };
    };
  };
}
