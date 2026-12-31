{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  cfg = host.lucy.services.ap515webui;
  unit = host.systemd.services.ap515-webui;
  execStart = unit.serviceConfig.ExecStart or "";
  vhostsText = builtins.toJSON host.services.caddy.virtualHosts;
  checkAll =
    cfg.enable
    && cfg.mock
    && cfg.listen == "127.0.0.1:8915"
    && cfg.apUrl == "https://10.8.0.141:4343"
    && lib.hasInfix "ap515-webui" execStart
    && lib.hasInfix "-listen 127.0.0.1:8915" execStart
    && lib.hasInfix "-mock" execStart
    && (unit.serviceConfig.DynamicUser or false)
    && lib.hasInfix "ap515.gelbetasse.org" vhostsText
    && lib.hasInfix "127.0.0.1:8915" vhostsText
    # Loopback only: no firewall opening (mireo Caddy + VPS TLS in front).
    && !(lib.elem 8915 (host.networking.firewall.allowedTCPPorts or [ ]));
in
assert checkAll;
pkgs.runCommand "ap515-webui-check"
  {
    inherit checkAll;
  }
  ''
    set -euo pipefail
    echo "=== AP515-WEBUI (public demo, mock mode, loopback behind Caddy) ==="
    execStart=${pkgs.writeText "ap515-webui-exec.txt" execStart}
    vhostsText=${pkgs.writeText "ap515-webui-vhosts.txt" vhostsText}
    for pat in "ap515-webui" "-listen 127.0.0.1:8915" "-ap-url https://10.8.0.141:4343" "-state-dir /var/lib/ap515-webui" "-mock"; do
      grep -q -- "$pat" "$execStart" || { echo "FAIL: missing in ExecStart: $pat" >&2; exit 1; }
    done
    for pat in "ap515.gelbetasse.org" "127.0.0.1:8915"; do
      grep -q -- "$pat" "$vhostsText" || { echo "FAIL: missing in Caddy vhosts: $pat" >&2; exit 1; }
    done
    echo "  OK: mock demo service on loopback, public vhost wired, no firewall opening"
    touch "$out"
  ''
