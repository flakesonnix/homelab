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
  # LAN exits: one tunnel per country (lan-vpn-exits.nix is the single
  # source shared with lan-vpn.nix). The first relay whose hostname
  # starts with relayPrefix wins, so exact relay numbers never rot.
  exits = import ./lan-vpn-exits.nix;
  provision =
    secretDir: relayPrefix: forLan: table:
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
        wireguard-tools
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        set -eu

        install -d -m0700 ${secretDir}
        ${lib.optionalString forLan ''
          # Keep working without the API on reboot, but refresh the peer on
          # a relay change. The registered client address is relay-independent.
          address=
          if [ -s ${keyFile} ] && [ -s ${confFile} ]; then
            if grep -Eq '^# Mullvad relay: ${relayPrefix}' ${confFile}; then
              exit 0
            fi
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
        relays=$(curl -fsSL --retry 3 --connect-timeout 10 \
          https://api.mullvad.net/public/relays/wireguard/v1/)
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
        ''}address=$(printf '%s' "$account" | curl -fsSL --retry 3 --connect-timeout 10 -X POST \
          https://api.mullvad.net/wg \
          --data-urlencode "account@-" \
          --data-urlencode "pubkey=$publicKey")
        ${lib.optionalString forLan "fi\n"}case "$address" in
          10.*) ;;
          *)
            echo "mullvad-wg-conf: unexpected API response: $address" >&2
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
        chmod 600 "$tmp"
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
    map (e: lib.nameValuePair e.iface { configFile = "${e.dir}/wg.conf"; }) exits
  );

  # One provisioner + wg-quick unit per LAN exit country (provisioners
  # run only via wg-quick partOf, wantedBy cleared, like the single
  # LAN tunnel before). The guest's VPN namespace needs the nixarr
  # config before the VM starts, so microvm@nixarr requires it. No
  # /data dependency: it always runs at boot before the VM.
  systemd.services = {
    mullvad-wg-conf = provision nixarrDir "se-sto-wg-001" false 0;
    "microvm@nixarr" = {
      requires = [ "mullvad-wg-conf.service" ];
      after = [ "mullvad-wg-conf.service" ];
    };
  }
  // lib.listToAttrs (
    map (
      e:
      lib.nameValuePair e.confUnit (
        (provision e.dir e.relayPrefix true e.table)
        // {
          wantedBy = [ ];
        }
      )
    ) exits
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
