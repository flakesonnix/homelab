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
  lanDir = "/var/lib/mullvad-lan";
  accountFile = "/run/secrets/mullvad/account";
  lanRelay = "nl-ams-wg-004";
  provision =
    secretDir: relay: forLan:
    let
      keyFile = "${secretDir}/wg.key";
      confFile = "${secretDir}/wg.conf";
    in
    {
      description = "Generate Mullvad WireGuard config for ${
        if forLan then "the LAN" else baseNameOf secretDir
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
            if grep -Fxq '# Mullvad relay: ${relay}' ${confFile}; then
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

        echo "Looking up Mullvad relay ${relay}"
        relays=$(curl -fsSL --retry 3 --connect-timeout 10 \
          https://api.mullvad.net/public/relays/wireguard/v1/)
        peerKey=$(printf '%s' "$relays" | jq -r --arg host "${relay}" \
          '[.countries[].cities[].relays[] | select(.hostname == $host)][0].public_key')
        endpointIp=$(printf '%s' "$relays" | jq -r --arg host "${relay}" \
          '[.countries[].cities[].relays[] | select(.hostname == $host)][0].ipv4_addr_in')
        if [ -z "$peerKey" ] || [ "$peerKey" = null ] || [ -z "$endpointIp" ] || [ "$endpointIp" = null ]; then
          echo "mullvad-wg-conf: relay ${relay} not found" >&2
          exit 1
        fi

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
        ${lib.optionalString forLan "# Mullvad relay: ${relay}\n"}[Interface]
        PrivateKey = $privateKey
        Address = $address
        ${if forLan then "Table = 808" else "DNS = 10.64.0.1"}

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

  systemd.services.mullvad-wg-conf = provision nixarrDir "se-sto-wg-001" false;
  # NanoClaw guest: own keypair, conf shared read-only into the guest
  # (microvm@nanoclaw requires this unit, see nanoclaw-microvm.nix).
  systemd.services.mullvad-nanoclaw-conf =
    provision "/var/lib/microvms/nanoclaw/wg" "se-sto-wg-001"
      false;
  systemd.services.mullvad-lan-conf = (provision lanDir lanRelay true) // {
    wantedBy = [ ];
  };

  networking.wg-quick.interfaces.wg-lan.configFile = "${lanDir}/wg.conf";
  systemd.services.wg-quick-wg-lan = {
    requires = [ "mullvad-lan-conf.service" ];
    after = [ "mullvad-lan-conf.service" ];
    partOf = [ "mullvad-lan-conf.service" ];
  };

  # The guest's VPN namespace needs the config before nixarr starts. No /data
  # dependency: this provisioner always runs at boot before the VM.
  systemd.services."microvm@nixarr" = {
    requires = [ "mullvad-wg-conf.service" ];
    after = [ "mullvad-wg-conf.service" ];
  };
}
