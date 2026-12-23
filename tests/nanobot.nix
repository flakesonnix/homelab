{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.nanobot.config.config;
  configFile = pkgs.writeText "nanobot-config.json" guest.environment.etc."nanobot/config.json".text;
in
# Host Ollama (gpu.nix, GTX 1070 permanently) is the model's home:
# br0-only 11434; no VFIO/gaming consumers remain.
assert host.services.ollama.enable;
assert builtins.elem 11434 host.networking.firewall.interfaces.br0.allowedTCPPorts;
assert !(host ? microvm && host.microvm.vms ? gaming);
assert !(host ? microvm && host.microvm.vms ? windows-gaming);
assert !builtins.elem "vfio_pci" host.boot.kernelModules;
assert !builtins.elem "intel_iommu=on" host.boot.kernelParams;
assert !lib.any (p: p ? name && lib.hasPrefix "gpu-switch" p.name) host.environment.systemPackages;
# VM shape: lightweight Python gateway (smoke-tested 2026-12-23);
# 1536 MiB vs the former OpenClaw guest's 2304 MiB.
assert guest.microvm.mem == 1536;
assert guest.microvm.vcpu == 2;
# Sleep mode: no autostart until a messaging channel exists.
assert !host.microvm.vms.nanobot.autostart;
assert
  guest.networking.firewall.allowedTCPPorts == [
    22
    8765
  ];
assert builtins.any (
  v: v.image == "nanobot-data.img" && v.mountPoint == "/var/lib/nanobot" && v.size == 4096
) guest.microvm.volumes;
assert guest.users.users.nanobot.isSystemUser;
# DNS: nanobot.home.arpa resolves to mireo (.1) via the sso-web native
# loginHosts override — Caddy terminates TLS there and proxies to the
# guest (vm-ips .39); the guest's own address stays DHCP-reserved.
assert builtins.elem "nanobot.home.arpa,nanobot,10.8.0.1,fd00:cafe:1::1"
  host.services.dnsmasq.settings.host-record;
assert host.services.caddy.virtualHosts ? "https://nanobot.home.arpa";
# Gateway service: websocket secret from the first-boot generated env
# file, config from the writable volume copy (nanobot-setup).
assert lib.hasInfix "nanobot gateway"
  guest.systemd.services.nanobot-gateway.serviceConfig.ExecStart;
assert guest.systemd.services.nanobot-gateway.serviceConfig.User == "nanobot";
assert
  guest.systemd.services.nanobot-gateway.serviceConfig.EnvironmentFile
  == "/var/lib/nanobot/.nanobot/secret.env";
assert builtins.elem "nanobot-gateway.service" guest.systemd.services.nanobot-setup.requiredBy;
assert lib.hasInfix "NANOBOT_WEBSOCKET_SECRET" guest.systemd.services.nanobot-setup.script;
assert lib.hasInfix "/etc/nanobot/config.json" guest.systemd.services.nanobot-setup.script;
# Config template: OpenAI-compatible Ollama API on the host, local
# model primary, websocket secret via env substitution.
assert lib.hasInfix "http://10.8.0.1:11434/v1" guest.environment.etc."nanobot/config.json".text;
assert lib.hasInfix "qwen2.5-coder:7b-instruct-q4_K_M"
  guest.environment.etc."nanobot/config.json".text;
assert lib.hasInfix "\${NANOBOT_WEBSOCKET_SECRET}" guest.environment.etc."nanobot/config.json".text;
assert lib.hasInfix "\"websocketRequiresToken\":true"
  guest.environment.etc."nanobot/config.json".text;
pkgs.runCommand "nanobot-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
  jq -e '.providers.ollama.apiBase == "http://10.8.0.1:11434/v1"' ${configFile} >/dev/null
  jq -e '.modelPresets.primary.model == "qwen2.5-coder:7b-instruct-q4_K_M"' ${configFile} >/dev/null
  jq -e '.agents.defaults.modelPreset == "primary"' ${configFile} >/dev/null
  jq -e '.channels.websocket.port == 8765 and .channels.websocket.websocketRequiresToken == true' ${configFile} >/dev/null
  touch "$out"
''
