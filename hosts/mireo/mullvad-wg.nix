# Provision the Mullvad wg-quick config consumed by the nixarr microVM.
#
# The account number lives in host sops (never in the Nix store). The WireGuard
# private key and generated config are runtime files under
# /var/lib/microvms/nixarr/wg, shared read-only into the guest. Nothing here
# depends on /data, which is optional. Mullvad discontinued port forwarding in
# 2023, so this is an outbound-only tunnel (no forwarded port to publish).
{ pkgs, ... }:
let
  secretDir = "/var/lib/microvms/nixarr/wg";
  keyFile = "${secretDir}/wg.key";
  confFile = "${secretDir}/wg.conf";
  accountFile = "/run/secrets/mullvad/account";
  # Exit relay; change here if you want a different Mullvad location.
  relay = "se-sto-wg-001";
in
{
  sops.secrets."mullvad/account" = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  systemd.tmpfiles.rules = [
    "d ${secretDir} 0700 root root - -"
  ];

  systemd.services.mullvad-wg-conf = {
    description = "Generate Mullvad WireGuard config for the nixarr VM";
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

      mkdir -p ${secretDir}
      if [ ! -s ${keyFile} ]; then
        wg genkey > ${keyFile}
      fi
      chmod 600 ${keyFile}

      account=$(cat ${accountFile})
      privateKey=$(cat ${keyFile})
      publicKey=$(printf '%s' "$privateKey" | wg pubkey)

      echo "mullvad-wg-conf: registering key for ${relay}"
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

      address=$(curl -fsSL --retry 3 --connect-timeout 10 -X POST \
        https://api.mullvad.net/wg \
        --data-urlencode "account=$account" \
        --data-urlencode "pubkey=$publicKey")
      case "$address" in
        10.*) ;;
        *)
          echo "mullvad-wg-conf: unexpected API response: $address" >&2
          exit 1
          ;;
      esac

      tmp=$(mktemp ${secretDir}/wg.conf.XXXXXX)
      cat > "$tmp" <<EOF
      [Interface]
      PrivateKey = $privateKey
      Address = $address
      DNS = 10.64.0.1

      [Peer]
      PublicKey = $peerKey
      Endpoint = $endpointIp:51820
      AllowedIPs = 0.0.0.0/0, ::/0
      EOF
      chmod 600 "$tmp"
      mv -f "$tmp" ${confFile}
      echo "mullvad-wg-conf: wrote ${confFile}"
    '';
  };

  # The guest's VPN namespace needs the config before nixarr starts. No /data
  # dependency: this provisioner always runs at boot before the VM.
  systemd.services."microvm@nixarr" = {
    requires = [ "mullvad-wg-conf.service" ];
    after = [ "mullvad-wg-conf.service" ];
  };
}
