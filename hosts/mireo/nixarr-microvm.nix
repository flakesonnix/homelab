# nixarr media stack microVM (br0, behind Caddy on mireo).
# Prowlarr/Sonarr/Radarr/Bazarr + qBittorrent + FlareSolverr. Media and app
# state live in dedicated microVM volumes, independent of /data.
# Jellyfin playback runs directly on the mireo host (services.jellyfin).
#
# VPN: all services run in nixarr's WireGuard namespace. Mullvad discontinued
# port forwarding in 2023, so there is no inbound port to publish. The host
# side (mullvad-wg.nix) generates wg.conf from the sops account number into
# /var/lib/microvms/nixarr/wg, shared read-only into the guest.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # nixarr's wgConf is a Nix path type; a store symlink keeps the runtime file
  # out of the store and out of a build-time copy on a different host.
  wgConfLink = pkgs.runCommand "nixarr-wg-conf" { } ''
    mkdir -p $out
    ln -s /run/secrets/nixarr/wg.conf $out/wg.conf
  '';
  vmIp = (import ./vm-ips.nix).nixarr;
  # Deterministic tap MAC, same formula as microvm-base.nix. Restrict the
  # guest's LAN network to it: matching Type=ether would also claim the VPN
  # veth and detach it from wg-br, killing all DNATed WebUIs.
  hexDigit =
    d:
    builtins.elemAt [
      "0"
      "1"
      "2"
      "3"
      "4"
      "5"
      "6"
      "7"
      "8"
      "9"
      "a"
      "b"
      "c"
      "d"
      "e"
      "f"
    ] d;
  lastOctet = lib.toInt (lib.last (lib.splitString "." vmIp));
  lanMac = "02:00:00:10:08:${hexDigit (builtins.div lastOctet 16)}${hexDigit (lib.mod lastOctet 16)}";
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "nixarr";
      ip = vmIp;
      # Never exactly 2048 MB (QEMU hangs, microvm.nix#171).
      mem = 1792; # minimum tier (2026-12-23): live guest used ~1.1G idle; with the *arr services running the anon floor is ~1.5G, so 1024/1536 would OOM
      vcpu = 4;
      tcpPorts = [
        22
        9696 # Prowlarr
        8989 # Sonarr
        7878 # Radarr
        6767 # Bazarr
        5252 # qBittorrent (qui WebUI)
      ];
      volumes = [
        {
          image = "nixarr-state.img";
          mountPoint = "/var/lib/nixarr";
          size = 8192;
        }
        {
          image = "nixarr-media.img";
          mountPoint = "/media";
          # 2026-12-17: 16G -> 116G (+100G for qBittorrent downloads in
          # /media/qbittorrent). Image on mireo grown offline via
          # truncate + resize2fs; microvm.nix does not resize existing images.
          size = 118784;
        }
      ];
      shares = [
        {
          tag = "nixarr-secrets";
          source = "/var/lib/microvms/nixarr/wg";
          mountPoint = "/run/secrets/nixarr";
          readOnly = true;
        }
      ];
      config = {
        imports = [
          inputs.nixarr.nixosModules.default
          (import ./ldap-web-guard.nix [
            5252
            6767
            7878
            8989
            9696
            8085
          ])
        ];

        # The SSO gateway is the only browser login. API keys are retained.
        services.sonarr.settings.auth.method = "External";
        services.radarr.settings.auth.method = "External";
        services.prowlarr.settings.auth.method = "External";
        # Prowlarr reaches FlareSolverr over loopback inside the shared VPN
        # namespace. No LAN port mapping or reverse proxy for its unauthed API.
        services.flaresolverr.enable = true;
        systemd.services.flaresolverr = {
          environment.HOST = "127.0.0.1";
          vpnConfinement = {
            enable = true;
            vpnNamespace = "wg";
          };
        };
        # nixarr supplies its own Bazarr unit, so the nixpkgs settings option
        # is not used. Dynaconf's environment override also beats old UI state.
        systemd.services.bazarr.environment.DYNACONF_AUTH__TYPE = "@none None";
        systemd.services.qui.environment = {
          QUI__AUTH_DISABLED = "true";
          QUI__I_ACKNOWLEDGE_THIS_IS_A_BAD_IDEA = "true";
          QUI__AUTH_DISABLED_ALLOWED_CIDRS = "10.8.0.1/32";
          QUI__ALLOWED_HOSTS = "qbittorrent.home.arpa";
        };

        nixarr = {
          enable = true;
          mediaDir = "/media";
          stateDir = "/var/lib/nixarr";
          vpn = {
            enable = true;
            wgConf = "${wgConfLink}/wg.conf";
            # Local ULA/LAN range is already covered by nixarr's defaults;
            # keep this explicit so the VM's 10.8.0.0/24 stays reachable.
            accessibleFrom = [ "10.8.0.0/24" ];
            # Mullvad removed port forwarding in 2023: no open{Tcp,Udp}Ports.
          };

          # No in-guest nginx: vpn-confinement DNATs these ports straight
          # into the namespace, so mireo's Caddy can proxy to the VM IP.
          prowlarr = {
            enable = true;
            vpn = {
              enable = true;
              configureNginx = false;
            };
          };
          sonarr = {
            enable = true;
            vpn = {
              enable = true;
              configureNginx = false;
            };
          };
          radarr = {
            enable = true;
            vpn = {
              enable = true;
              configureNginx = false;
            };
          };
          bazarr = {
            enable = true;
            vpn = {
              enable = true;
              configureNginx = false;
            };
          };
          qbittorrent = {
            enable = true;
            vpn.enable = true;
          };
        };

        # Defence in depth: even if an nixarr module adds an nginx vhost,
        # it must never run in this guest. Caddy on mireo is the only proxy.
        services.nginx.enable = lib.mkForce false;

        # Only the QEMU tap is the LAN link. The generic Type=ether match in
        # microvm-base.nix also grabs veth-wg-br and detaches it from wg-br.
        systemd.network.networks."20-lan".matchConfig = lib.mkForce {
          MACAddress = lanMac;
        };

        # Safety net if the bridge port is ever detached again (e.g. wg
        # restart): re-attach it so the DNATed WebUI ports stay reachable.
        systemd.services."wg-bridge-fix" = {
          description = "Re-attach VPN veth to wg-br";
          wantedBy = [ "multi-user.target" ];
          after = [
            "wg.service"
            "systemd-networkd.service"
          ];
          requires = [ "wg.service" ];
          unitConfig.PartOf = [ "wg.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          path = [ pkgs.iproute2 ];
          script = ''
            if ip link show wg-br >/dev/null 2>&1 && ip link show veth-wg-br >/dev/null 2>&1; then
              ip link set veth-wg-br master wg-br
            fi
          '';
        };
      };
    })
  ];
}
