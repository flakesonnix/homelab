{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.openclaw.config.config;
  ocVersion = self.nixosConfigurations.mireo.pkgs.openclaw.version;
  configFile = pkgs.writeText "openclaw.json" guest.environment.etc."openclaw/openclaw.json".text;
in
# Host Ollama (gpu.nix) is the model's home: br0-only 11434.
assert host.services.ollama.enable;
assert builtins.elem 11434 host.networking.firewall.interfaces.br0.allowedTCPPorts;
# nixpkgs insecure pin must follow the flake's openclaw version, and
# must be allowlisted on the host instance the guest pkgs derive from.
assert builtins.elem "openclaw-${ocVersion}" host.nixpkgs.config.permittedInsecurePackages;
# VM shape: measured gateway RSS is ~1.3 GiB idle / 1.8 GiB after chats
# (2026-12-14), and exactly 2048 hangs QEMU (microvm.nix#171).
assert guest.microvm.mem == 2304;
assert guest.microvm.vcpu == 2;
# Autostart on (2026-12-27): gateway wanted usable by default.
assert host.microvm.vms.openclaw.autostart;
# Gateway sandboxing (agent parses untrusted content).
assert guest.systemd.services.openclaw-gateway.serviceConfig.ProtectSystem == "strict";
assert guest.systemd.services.openclaw-gateway.serviceConfig.NoNewPrivileges;
assert lib.hasInfix "install -d -m 0700" guest.systemd.services.openclaw-setup.script;
assert
  guest.networking.firewall.allowedTCPPorts == [
    22
    18789
  ];
assert builtins.any (
  v: v.image == "openclaw-data.img" && v.mountPoint == "/var/lib/openclaw" && v.size == 4096
) guest.microvm.volumes;
assert guest.users.users.openclaw.isSystemUser;
# DNS terminates on the host (.1): Caddy reverse proxy + ldap-guard
# in front (dhcp-host reservation still pins the guest IP .38).
assert builtins.elem "openclaw.intrnl.home.arpa,openclaw.home.arpa,openclaw,10.8.0.1,fd00:cafe:1::1"
  host.services.dnsmasq.settings.host-record;
assert lib.hasInfix "forward_auth 127.0.0.1:9099"
  host.services.caddy.virtualHosts."https://openclaw.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy 10.8.0.38:18789"
  host.services.caddy.virtualHosts."https://openclaw.home.arpa".extraConfig;
assert lib.hasInfix "\"https://openclaw.home.arpa\""
  guest.environment.etc."openclaw/openclaw.json".text;
# Gateway service: token from the first-boot generated env file, config
# from the writable volume copy installed by openclaw-setup.
assert lib.hasInfix "openclaw gateway run"
  guest.systemd.services.openclaw-gateway.serviceConfig.ExecStart;
assert guest.systemd.services.openclaw-gateway.serviceConfig.User == "openclaw";
assert
  guest.systemd.services.openclaw-gateway.serviceConfig.EnvironmentFile
  == "/var/lib/openclaw/.openclaw/token.env";
assert builtins.elem "openclaw-gateway.service" guest.systemd.services.openclaw-setup.requiredBy;
assert lib.hasInfix "OPENCLAW_GATEWAY_TOKEN" guest.systemd.services.openclaw-setup.script;
assert lib.hasInfix "/etc/openclaw/openclaw.json" guest.systemd.services.openclaw-setup.script;
# Config template: native Ollama API on the host, local model primary,
# gateway token via env substitution (never a secret in the store).
assert lib.hasInfix "http://10.8.0.1:11434" guest.environment.etc."openclaw/openclaw.json".text;
assert lib.hasInfix "\"api\":\"ollama\"" guest.environment.etc."openclaw/openclaw.json".text;
assert lib.hasInfix "ollama/qwen3:8b" guest.environment.etc."openclaw/openclaw.json".text;
assert lib.hasInfix "\${OPENCLAW_GATEWAY_TOKEN}"
  guest.environment.etc."openclaw/openclaw.json".text;
pkgs.runCommand "openclaw-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
  jq -e '.gateway.mode == "local" and .gateway.bind == "lan" and .gateway.port == 18789' ${configFile} >/dev/null
  jq -e '.models.providers.ollama.baseUrl == "http://10.8.0.1:11434"' ${configFile} >/dev/null
  jq -e '.agents.defaults.model.primary == "ollama/qwen3:8b"' ${configFile} >/dev/null
  jq -e '.models.providers.ollama.models[0].params.num_ctx == 16384' ${configFile} >/dev/null
  touch "$out"
''
