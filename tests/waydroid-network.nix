{
  pkgs,
  lib,
  self,
}:
let
  cfg = self.nixosConfigurations.p53.config;
  package = cfg.virtualisation.waydroid.package;
  init = cfg.systemd.services.waydroid-gapps-init;
  # Upstream ships waydroid-net.sh as a makeCWrapper binary around this
  # inner script (the wrapper prepends the real dnsmasq/iproute2/nftables
  # PATH we must stub out), so the harness drives the wrapped script
  # directly. If upstream moves/renames it, the cp below fails loudly.
  networkWrapped = "${package}/lib/waydroid/data/scripts/.waydroid-net.sh-wrapped";
in
assert lib.assertMsg (
  cfg.virtualisation.waydroid.enable
  && package.drvPath == self.nixosConfigurations.p53.pkgs.waydroid-nftables.drvPath
  &&
    cfg.systemd.services.waydroid-container.serviceConfig.ExecStart
    == "${package}/bin/waydroid container start"
  && init.serviceConfig.ExecStart == "${package}/bin/waydroid init -s GAPPS"
  && lib.any (p: p.drvPath == package.drvPath) init.path
  && lib.all (
    p: (p.pname or "") != "waydroid" || p.drvPath == package.drvPath
  ) cfg.environment.systemPackages
) "Waydroid CLI, container and GApps init must use the nftables package";
pkgs.runCommand "waydroid-network" { nativeBuildInputs = [ pkgs.gawk ]; } ''
  set -euo pipefail
  export STATE="$PWD/state"
  export LOG="$PWD/calls.log"
  : > "$LOG"
  : > "$LOG.nft"

  # --- fixtures: config the script reads, fake /proc + /sys trees ---
  mkdir -p "$STATE/var/lib/waydroid/lxc/waydroid" \
           "$STATE/proc/sys/net/ipv4" \
           "$STATE/proc/sys/net/ipv6/conf/waydroid0" \
           "$STATE/sys/class/net" \
           stub
  echo 'lxc.net.0.link = waydroid0' > "$STATE/var/lib/waydroid/lxc/waydroid/config"

  # --- stateful command stubs (log argv, mimic kernel-visible state) ---
  cat > stub/ip <<'EOF'
  #!/bin/sh
  echo "ip $*" >> "$LOG"
  case "$*" in
    "link add dev "*" type bridge")
      dev=$(printf '%s' "$*" | sed -n 's/.*link add dev \([^ ]*\).*/\1/p')
      if [ -e "$STATE/sys/class/net/$dev" ]; then
        echo "ip: device $dev already exists" >&2; exit 1
      fi
      mkdir -p "$STATE/sys/class/net/$dev/brif"
      ;;
    "link delete "*)
      dev=$(printf '%s' "$*" | awk '{print $NF}')
      rm -rf "$STATE/sys/class/net/$dev"
      ;;
    "addr add "*)
      dev=$(printf '%s' "$*" | sed -n 's/.* dev \([^ ]*\).*/\1/p')
      if [ ! -d "$STATE/sys/class/net/$dev" ]; then
        echo "ip: no such device $dev" >&2; exit 1
      fi
      ;;
  esac
  exit 0
  EOF

  cat > stub/nft <<'EOF'
  #!/bin/sh
  echo "nft $*" >> "$LOG"
  case "$*" in
    "list ruleset") exit 0 ;;
  esac
  printf '%s\n' "$1" >> "$LOG.nft"
  printf '%s\n' "$1" | grep -q "add table inet lxc" && mkdir -p "$STATE/nft/inet-lxc"
  printf '%s\n' "$1" | grep -q "add table ip lxc" && mkdir -p "$STATE/nft/ip-lxc"
  printf '%s\n' "$1" | grep "delete table" | while read -r _ _ fam name _; do
    name=$(printf '%s' "$name" | tr -d ';')
    rm -rf "$STATE/nft/$fam-$name"
  done
  exit 0
  EOF

  cat > stub/dnsmasq <<'EOF'
  #!/bin/sh
  echo "dnsmasq $*" >> "$LOG"
  pidfile=""
  for a in "$@"; do
    case "$a" in
      --pid-file=*) pidfile="''${a#--pid-file=}" ;;
      --dhcp-leasefile=*) touch "''${a#--dhcp-leasefile=}" 2>/dev/null || true ;;
    esac
  done
  sleep 60 >/dev/null 2>&1 &
  if [ -n "$pidfile" ]; then echo $! > "$pidfile"; fi
  exit 0
  EOF

  cat > stub/getent <<'EOF'
  #!/bin/sh
  echo "getent $*" >> "$LOG"
  exit 0
  EOF

  cat > stub/lxc-info <<'EOF'
  #!/bin/sh
  echo "lxc-info $*" >> "$LOG"
  echo "5.0.0"
  exit 0
  EOF

  # nft path is mandatory: any iptables invocation fails the test.
  cat > stub/iptables <<'EOF'
  #!/bin/sh
  echo "iptables $*" >> "$LOG"
  echo "iptables must not be invoked (nftables path expected)" >&2
  exit 99
  EOF
  cp stub/iptables stub/iptables-legacy
  cp stub/iptables stub/ip6tables
  cp stub/iptables stub/ip6tables-legacy
  chmod +x stub/*

  # --- harness: copy inner script, retarget absolute paths to $STATE ---
  cp ${networkWrapped} waydroid-net.sh
  grep -q "add table inet lxc" waydroid-net.sh
  sed -i \
    -e "s|/run/waydroid-lxc|$STATE/run/waydroid-lxc|g" \
    -e "s|/var/lib|$STATE/var/lib|g" \
    -e "s|/sys/class/net|$STATE/sys/class/net|g" \
    -e "s|/proc/sys|$STATE/proc/sys|g" \
    waydroid-net.sh

  for attempt in 1 2; do
    echo "=== network start $attempt (nftables) ==="
    PATH="$PWD/stub:$PATH" bash waydroid-net.sh start
    test -f "$STATE/run/waydroid-lxc/network_up"
    test -d "$STATE/sys/class/net/waydroid0"
    kill -0 "$(cat "$STATE/run/waydroid-lxc/dnsmasq.pid")"
    grep -Fq '192.168.240.1/24' "$LOG"
    grep -Fq 'add table inet lxc' "$LOG.nft"
    grep -Fq 'add chain inet lxc input' "$LOG.nft"
    grep -Fq 'dport { 53, 67 }' "$LOG.nft"
    grep -Fq 'iifname waydroid0' "$LOG.nft"
    grep -Fq 'oifname waydroid0' "$LOG.nft"
    grep -Fq 'add table ip lxc' "$LOG.nft"
    grep -Fq 'masquerade' "$LOG.nft"
    grep -Fq -- '--dhcp-range 192.168.240.2,192.168.240.254' "$LOG"
    grep -Fq -- '--listen-address 192.168.240.1' "$LOG"
    grep -Fq -- '--interface=waydroid0' "$LOG"
    ! grep -q '^iptables' "$LOG"

    echo "=== network stop $attempt (cleanup) ==="
    PATH="$PWD/stub:$PATH" bash waydroid-net.sh stop
    test ! -e "$STATE/run/waydroid-lxc/network_up"
    test ! -e "$STATE/run/waydroid-lxc/dnsmasq.pid"
    test ! -e "$STATE/sys/class/net/waydroid0"
    test ! -e "$STATE/nft/inet-lxc"
    test ! -e "$STATE/nft/ip-lxc"
    grep -Fq 'delete table inet lxc' "$LOG.nft"
    grep -Fq 'delete table ip lxc' "$LOG.nft"
    ! grep -q '^iptables' "$LOG"
  done

  echo "waydroid network (stubbed ip/nft/dnsmasq): OK"
  touch "$out"
''
