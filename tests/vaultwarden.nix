{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.vaultwarden.config.config;
  cfg = guest.services.vaultwarden.config;
  configJson = pkgs.writeText "vaultwarden-config.json" (builtins.toJSON cfg);
in
# Guest shape: tiny sqlite service on its own volume (migrated from the
# gelbetasse Docker container 2026-12-28); host Caddy is the sole caller.
assert guest.microvm.mem == 512;
assert guest.microvm.vcpu == 1;
assert guest.networking.firewall.allowedTCPPorts == [ 22 ];
assert lib.hasInfix "--dport 8222" guest.networking.firewall.extraCommands;
assert lib.hasInfix "10.8.0.1" guest.networking.firewall.extraCommands;
assert builtins.any (
  v: v.image == "vaultwarden-data.img" && v.mountPoint == "/var/lib/vaultwarden" && v.size == 2048
) guest.microvm.volumes;
assert guest.users.users.vaultwarden.isSystemUser;
# Staged admin-token env file (host sops template -> guest tmpfs).
assert builtins.elem "/run/vaultwarden/environment" guest.services.vaultwarden.environmentFile;
assert
  host.sops.templates."vaultwarden/environment".path
  == "/run/secrets/rendered/vaultwarden/environment";
assert lib.hasInfix "ADMIN_TOKEN=<SOPS:" host.sops.templates."vaultwarden/environment".content;
assert host.sops.secrets ? "vaultwarden/admin-token";
assert builtins.elem "vaultwarden.service"
  guest.systemd.services.vaultwarden-secrets-setup.requiredBy;
# Config parity with the old gelbetasse compose.yaml.
assert cfg.DOMAIN == "https://vault.gelbetasse.org";
assert cfg.SIGNUPS_ALLOWED == false;
assert cfg.SIGNUPS_DOMAINS_WHITELIST == "gelbetasse.org";
assert cfg.INVITATIONS_ALLOWED == false;
assert cfg.ENABLE_WEBSOCKET == true;
assert cfg.ROCKET_ADDRESS == "0.0.0.0";
assert cfg.ROCKET_PORT == 8222;
# Public path: gelbetasse Caddy (vault.caddy fragment) -> Tailscale ->
# mireo Caddy vhost -> guest .40:8222.
assert host.services.caddy.virtualHosts ? "http://vault.gelbetasse.org";
assert lib.hasInfix "reverse_proxy 10.8.0.40:8222"
  host.services.caddy.virtualHosts."http://vault.gelbetasse.org".extraConfig;
assert lib.hasInfix "vault.gelbetasse.org" (builtins.readFile ../hosts/gelbetasse/vault.caddy);
assert lib.hasInfix "mireo.tail8513b8.ts.net:80" (
  builtins.readFile ../hosts/gelbetasse/vault.caddy
);
pkgs.runCommand "vaultwarden-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
  jq -e '.DOMAIN == "https://vault.gelbetasse.org" and .SIGNUPS_ALLOWED == false and .INVITATIONS_ALLOWED == false and .ENABLE_WEBSOCKET == true and .ROCKET_PORT == 8222' ${configJson} >/dev/null
  touch "$out"
''
