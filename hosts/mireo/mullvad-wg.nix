# Provision separate Mullvad WireGuard keys for nixarr and the LAN gateway.
#
# The account number lives in host sops (never in the Nix store). The WireGuard
# private key and generated config are runtime files under
# /var/lib/microvms/nixarr/wg, shared read-only into the guest. Nothing here
# depends on /data, which is optional. Mullvad discontinued port forwarding in
# 2023, so this is an outbound-only tunnel (no forwarded port to publish).
{ lib, pkgs, ... }:
let
  nixarrDir = "/var/lib/microvms/nixarr/wg";
  accountFile = "/run/secrets/mullvad/account";
  # LAN exits: static tunnels (lan-vpn-exits.nix, systemd-started) plus
  # every other Mullvad location (lan-vpn-relays.nix, configs provisioned
  # at boot but tunnels started on demand by lan-vpn.py). The first relay
  # whose hostname starts with relayPrefix wins, so numbers never rot.
  exits = import ./lan-vpn-exits.nix;
  relays = import ./lan-vpn-relays.nix;
  provision =
    secretDir: relayPrefix: forLan: table: lanGroup:
    let
      keyFile = "${secretDir}/wg.key";
      confFile = "${secretDir}/wg.conf";
    in
    {
      description = "Generate Mullvad WireGuard config for ${
        if forLan then "LAN exit (${secretDir})" else baseNameOf secretDir
      }";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = with pkgs; [
        bash
        coreutils
        curl
        jq
        util-linux
        wireguard-tools
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
        # Hard bound: switch-to-configuration waits for this unit, so a
        # hung Mullvad API call must never stall activation (2027-01-01:
        # curl POST /wg hung unbounded after HTTP 429s, deploy timed out
        # in confirmation and mireo was left mid-switch). Relay-country
        # provisioners get longer: first boot staggers ~90 registrations.
        TimeoutStartSec = if lanGroup then "300s" else "120s";
      };
      script = ''
        set -eu

        install -d -m${
          if lanGroup then "0750" else "0700"
        }${lib.optionalString lanGroup " -g lan-vpn"} ${secretDir}
        ${lib.optionalString forLan "address=\n"}
        # Fast path (all tunnels incl. nixarr): a config for this exact
        # relay prefix already exists — never touch the API. Boots stay
        # offline-friendly and cannot trip Mullvad rate limits (HTTP 429
        # from ~90 parallel provisioners / repeated starts).
        if [ -s ${confFile} ] && grep -Eq '^# Mullvad relay: ${relayPrefix}' ${confFile}; then
          exit 0
        fi
        ${lib.optionalString forLan ''
          # Refresh the peer on a relay change; the registered client
          # address is relay-independent, keep it from the old config.
          if [ -s ${confFile} ]; then
            address=$(sed -n 's/^Address = //p' ${confFile})
          fi
        ''}
        if [ ! -s ${keyFile} ]; then
          wg genkey > ${keyFile}
        fi
        chmod 600 ${keyFile}

        ${lib.optionalString (!forLan) "account=$(cat ${accountFile})\n"}privateKey=$(cat ${keyFile})
        ${lib.optionalString (!forLan) "publicKey=$(printf '%s' \"$privateKey\" | wg pubkey)"}

        echo "Looking up Mullvad relay (prefix ${relayPrefix})"
        # Bounded curls (--max-time per attempt, --retry-max-time total):
        # an unreachable/rate-limiting API must fail fast, never hang
        # activation. Fallback below keeps any existing wg.conf working.
        # The relays list is cached on disk (refreshed at most daily,
        # serialized via flock) so ~90 per-country provisioners cause
        # exactly one API fetch, not ninety (HTTP 429).
        relays=
        cacheDir=/var/lib/mullvad-relays
        cacheFile=$cacheDir/list.json
        install -d -m0700 $cacheDir
        cache_fresh() {
          [ -s "$cacheFile" ] && [ $(( $(date +%s) - $(stat -c %Y "$cacheFile") )) -lt 86400 ]
        }
        if cache_fresh; then
          relays=$(cat "$cacheFile")
        else
          exec 9>$cacheDir/fetch.lock
          flock 9
          if cache_fresh; then
            relays=$(cat "$cacheFile")
          else
            relays=$(curl -fsSL --retry 2 --retry-delay 5 --retry-max-time 45 \
              --connect-timeout 10 --max-time 30 \
              https://api.mullvad.net/public/relays/wireguard/v1/) || relays=
            if [ -n "$relays" ]; then
              printf '%s' "$relays" > "$cacheFile.tmp"
              mv -f "$cacheFile.tmp" "$cacheFile"
            fi
          fi
          flock -u 9
          exec 9>&-
        fi
        if [ -z "$relays" ]; then
          if [ -s ${confFile} ]; then
            echo "mullvad-wg-conf: relay lookup failed, keeping existing ${confFile}" >&2
            exit 0
          fi
          echo "mullvad-wg-conf: relay lookup failed and no existing config" >&2
          exit 1
        fi
        relayLine=$(printf '%s' "$relays" | jq -r \
          '[.countries[].cities[].relays[] | select(.hostname | startswith("${relayPrefix}"))][0]
           | "\(.hostname)\t\(.public_key)\t\(.ipv4_addr_in)"')
        IFS="$(printf '\t')" read -r relay peerKey endpointIp <<< "$relayLine"
        if [ -z "$relay" ] || [ "$relay" = null ] || [ -z "$peerKey" ] || [ "$peerKey" = null ] \
          || [ -z "$endpointIp" ] || [ "$endpointIp" = null ]; then
          echo "mullvad-wg-conf: no relay with prefix ${relayPrefix} found" >&2
          exit 1
        fi
        echo "Using Mullvad relay $relay"

        ${lib.optionalString forLan ''
          if [ -z "$address" ]; then
            account=$(cat ${accountFile})
            publicKey=$(printf '%s' "$privateKey" | wg pubkey)
        ''}${lib.optionalString lanGroup ''
          # Spread first-boot registrations deterministically so ~90
          # parallel provisioners do not burst POST /wg (HTTP 429).
          sleep $(( $(printf '%s' '${secretDir}' | cksum | cut -d' ' -f1) % 45 ))
        ''}address=$(printf '%s' "$account" | curl -fsSL --retry 2 --retry-delay 10 \
          --retry-max-time 60 --connect-timeout 10 --max-time 30 -X POST \
          https://api.mullvad.net/wg \
          --data-urlencode "account@-" \
          --data-urlencode "pubkey=$publicKey") || address=
        ${lib.optionalString forLan "fi\n"}case "$address" in
          10.*) ;;
          *)
            # API down/rate-limited (e.g. HTTP 429): keep the last good
            # tunnel config instead of failing dependents (nixarr VM,
            # LAN wg exits) and stalling activation.
            if [ -s ${confFile} ]; then
              echo "mullvad-wg-conf: API failed (response: $address), keeping existing ${confFile}" >&2
              exit 0
            fi
            echo "mullvad-wg-conf: unexpected/failed API response: $address" >&2
            exit 1
            ;;
        esac

        tmp=$(mktemp ${secretDir}/wg.conf.XXXXXX)
        cat > "$tmp" <<EOF
        # Mullvad relay: $relay
        [Interface]
        PrivateKey = $privateKey
        Address = $address
        ${if forLan then "Table = ${toString table}" else "DNS = 10.64.0.1"}

        [Peer]
        PublicKey = $peerKey
        Endpoint = $endpointIp:51820
        AllowedIPs = ${if forLan then "0.0.0.0/0" else "0.0.0.0/0, ::/0"}
        ${lib.optionalString forLan "PersistentKeepalive = 25"}
        EOF
        chmod ${if lanGroup then "640" else "600"} "$tmp"
        ${lib.optionalString lanGroup "chgrp lan-vpn \"$tmp\";"}
        mv -f "$tmp" ${confFile}
        echo "mullvad-wg-conf: wrote ${confFile}"
      '';
    };
in
{
  sops.secrets."mullvad/account" = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  systemd.tmpfiles.rules = [ "d ${nixarrDir} 0700 root root - -" ];

  networking.wg-quick.interfaces = lib.listToAttrs (
    (map (e: lib.nameValuePair e.iface { configFile = "${e.dir}/wg.conf"; }) exits)
    ++ (map (
      e:
      lib.nameValuePair e.iface {
        configFile = "${e.dir}/wg.conf";
        autostart = false; # lan-vpn.py runs wg-quick on demand
      }
    ) relays)
  );

  # One provisioner per static LAN exit (run only via wg-quick partOf,
  # wantedBy cleared) plus one per relay country (run at boot via
  # wantedBy multi-user, so the config exists when a device selects
  # that country; group-readable so lan-vpn.py can wg-quick it up).
  # The guest's VPN namespace needs the nixarr config before the VM
  # starts, so microvm@nixarr requires it. No /data dependency: it
  # always runs at boot before the VM.
  systemd.services = {
    mullvad-wg-conf = provision nixarrDir "se-sto-wg-001" false 0 false;
    "microvm@nixarr" = {
      requires = [ "mullvad-wg-conf.service" ];
      after = [ "mullvad-wg-conf.service" ];
    };
  }
  // lib.listToAttrs (
    map (
      e:
      lib.nameValuePair e.confUnit (
        (provision e.dir e.relayPrefix true e.table false)
        // {
          wantedBy = [ ];
        }
      )
    ) exits
  )
  // lib.listToAttrs (
    map (e: lib.nameValuePair e.confUnit (provision e.dir e.relayPrefix true e.table true)) relays
  )
  // lib.listToAttrs (
    map (
      e:
      lib.nameValuePair "wg-quick-${e.iface}" {
        requires = [ "${e.confUnit}.service" ];
        after = [ "${e.confUnit}.service" ];
        partOf = [ "${e.confUnit}.service" ];
      }
    ) exits
  );
}
