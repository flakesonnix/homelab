{
  pkgs,
  lib,
  self,
}: let
  host = self.nixosConfigurations.p53.config;
  cfg = host.lucy.services.opencode-webui;
  unit = host.systemd.services.opencode-webui;
  execStart = unit.serviceConfig.ExecStart or "";
  checkAll =
    cfg.enable
    && cfg.port == 4097
    && cfg.listen == "0.0.0.0"
    && cfg.user == "lucy"
    && (unit.serviceConfig.User or "") == "lucy"
    && lib.hasInfix "opencode-webui" execStart
    && lib.hasInfix "--port 4097" execStart
    && lib.hasInfix "--opencode-bin" execStart
    && lib.elem 4097 (host.networking.firewall.allowedTCPPorts or []);
in
  assert checkAll;
    pkgs.runCommand "opencode-webui-check"
    {
      inherit checkAll;
      nativeBuildInputs = [pkgs.curl];
    }
    ''
      set -euo pipefail
      echo "=== OPENCODE-WEBUI (p53: sessions anzeigen + remote prompten, token-gated) ==="
      execStart=${pkgs.writeText "opencode-webui-exec.txt" execStart}
      for pat in "opencode-webui" "--port 4097" "--opencode-bin"; do
        grep -q -- "$pat" "$execStart" || { echo "FAIL: missing in ExecStart: $pat" >&2; exit 1; }
      done

      # Package smoke test: py_compile + auth gate + healthz + 502 without upstream.
      PYTHONPYCACHEPREFIX="$TMPDIR/pycache" ${pkgs.python3}/bin/python3 -m py_compile ${cfg.package}/share/opencode-webui/opencode_webui.py
      grep -q "OpenCode Sessions" ${cfg.package}/share/opencode-webui/index.html \
        || { echo "FAIL: index.html marker missing" >&2; exit 1; }

      export OPENCODE_WEBUI_TOKEN=test-token-123
      # Point discovery at a dead port so sessions calls fail fast with 502.
      export OPENCODE_BASE_URL=http://127.0.0.1:1
      ${cfg.package}/bin/opencode-webui --listen 127.0.0.1 --port 18099 &
      srv=$!
      trap 'kill $srv 2>/dev/null || true' EXIT
      for i in $(seq 1 50); do
        curl -fsS http://127.0.0.1:18099/api/healthz >/dev/null 2>&1 && break
        sleep 0.2
      done
      curl -fsS -o "$TMPDIR/index.out" http://127.0.0.1:18099/
      grep -q "OpenCode Sessions" "$TMPDIR/index.out" \
        || { echo "FAIL: / does not serve index.html" >&2; exit 1; }
      code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18099/api/sessions)
      [ "$code" = 401 ] || { echo "FAIL: unauthenticated /api/sessions = $code, want 401" >&2; exit 1; }
      code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer test-token-123' http://127.0.0.1:18099/api/sessions)
      [ "$code" = 502 ] || { echo "FAIL: authed /api/sessions (no upstream) = $code, want 502" >&2; exit 1; }
      kill $srv 2>/dev/null || true
      trap - EXIT
      echo "  OK: p53 service wiring, firewall port, py_compile, index, 401 without token, 502 without upstream"
      touch "$out"
    ''
