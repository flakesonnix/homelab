{ pkgs }:
pkgs.runCommand "lan-vpn-unit"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.curl
    ];
  }
  ''
    python3 ${../hosts/mireo/lan-vpn.py} selftest

    # HTTP smoke over a throwaway unix socket: legacy state migrates,
    # admin toggle persists exit/blocker, the JSON API reflects it and
    # the HTML shell renders (the NixOS VM test covers real routing).
    export STATE_DIRECTORY=$(mktemp -d)
    export LAN_VPN_NFT=$(command -v true)
    export LAN_VPN_WG=/nonexistent-wg
    export LAN_VPN_IP=/nonexistent-ip
    export LAN_VPN_LEASES=$(mktemp)
    export LAN_VPN_EXITS="[{\"id\":\"nl\",\"label\":\"Niederlande\",\"city\":\"Amsterdam\",\"flag\":\"NL\",\"iface\":\"wg-lan\",\"dir\":\"/var/lib/mullvad-lan\",\"table\":808,\"mark\":\"0x01000000\",\"static\":true,\"default\":true},{\"id\":\"de-fra\",\"label\":\"Deutschland\",\"city\":\"Frankfurt\",\"flag\":\"DE\",\"iface\":\"wg-lan-de-fra\",\"dir\":\"$STATE_DIRECTORY/tunnels/de-fra\",\"table\":822,\"mark\":\"0x03000000\",\"static\":false,\"default\":false}]"
    export LAN_VPN_BLOCKERS='[{"id":"none","label":"Keine Blocker","desc":"x","port":5354},{"id":"adguard","label":"Standard","desc":"y","port":5355},{"id":"strict","label":"Strikt","desc":"z","port":5356}]'
    printf '1700003600 02:00:00:00:00:02 10.8.0.2 handy *\n' > "$LAN_VPN_LEASES"
    printf '02:00:00:00:00:09\n' > "$STATE_DIRECTORY/devices"
    # Dynamic-country tunnel: provisioned-looking config + wg-quick stub.
    mkdir -p "$STATE_DIRECTORY/tunnels/de-fra"
    printf 'stub\n' > "$STATE_DIRECTORY/tunnels/de-fra/wg.conf"
    printf '#!/bin/sh\nexit 0\n' > "$STATE_DIRECTORY/wg-quick-stub"
    chmod +x "$STATE_DIRECTORY/wg-quick-stub"
    export LAN_VPN_WG_QUICK="$STATE_DIRECTORY/wg-quick-stub"

    python3 - "$STATE_DIRECTORY/smoke.sock" <<'PYEOF' &
    import importlib.util, sys
    from socketserver import UnixStreamServer
    spec = importlib.util.spec_from_file_location("lanvpn", "${../hosts/mireo/lan-vpn.py}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    with UnixStreamServer(sys.argv[1], mod.Handler) as srv:
        srv.serve_forever()
    PYEOF
    pid=$!
    trap 'kill $pid 2>/dev/null || true' EXIT
    sock="$STATE_DIRECTORY/smoke.sock"
    for i in $(seq 1 50); do
      [ -S "$sock" ] && curl -fs --unix-socket "$sock" http://localhost/healthz >/dev/null && break
      sleep 0.2
    done

    # Page renders with the legacy device (migrated to default exit).
    curl -fs --unix-socket "$sock" http://localhost/ | grep -q "LAN-VPN"
    curl -fs --unix-socket "$sock" http://localhost/ | grep -q "02:00:00:00:00:09"

    # Admin (local socket) switches a device to DE-FRA (dynamic country)
    # + strict via form POST; infra + on-demand wg-quick run through stubs.
    code=$(curl -fs --unix-socket "$sock" -o /dev/null -w '%{http_code}' \
      -H 'Origin: https://vpn.home.arpa' \
      --data mac=02:00:00:00:00:02 --data mode=on \
      --data exit=de-fra --data blocker=strict --data label=Handy http://localhost/)
    test "$code" = 303

    curl -fs --unix-socket "$sock" http://localhost/api/state > state.json
    grep -q '"mac": "02:00:00:00:00:02"' state.json
    grep -q '"exit": "de-fra"' state.json
    grep -q '"blocker": "strict"' state.json
    grep -q '"label": "Handy"' state.json
    grep -q '"vpn": true' state.json

    # JSON POST (JS path) works and returns fresh state.
    curl -fs --unix-socket "$sock" -H 'Origin: https://vpn.home.arpa' \
      -H 'Accept: application/json' \
      --data mac=02:00:00:00:00:02 --data mode=off http://localhost/ > resp.json
    grep -q '"ok": true' resp.json

    # Non-admins may not touch foreign MACs (no ownership info here:
    # LAN_VPN_IP is bogus, the lease is expired by wall-clock).
    code=$(curl -s --unix-socket "$sock" -o /dev/null -w '%{http_code}' \
      -H 'Origin: https://vpn.home.arpa' \
      -H 'Remote-User: natasha' -H 'Remote-Groups: users' -H 'X-Forwarded-For: 10.9.9.9' \
      --data mac=02:00:00:00:00:02 --data mode=on http://localhost/)
    test "$code" = 403

    kill $pid
    trap - EXIT
    touch "$out"
  ''
