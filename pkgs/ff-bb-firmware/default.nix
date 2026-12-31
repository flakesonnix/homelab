# lucy's custom Freifunk-Berlin (Falter) firmware for ff-bb.
#
# Renders data/hosts/ff-bb/settings.nix into an OpenWrt ImageBuilder
# FILES= overlay:
#   - etc/uci-defaults/zz99-ff-bb   first-boot application of the node
#     config (named zz99 so it runs after Falter's own uci-defaults
#     incl. the z95_* uplink presets, like a wizard run would)
#   - usr/lib/ff-bb/apply.sh        same script, persistent copy
#   - etc/init.d/ff-bb              boot service: re-applies the
#     declared UCI state on every boot (drift correction, like
#     lucy.services.ap515 on mireo) and reloads affected services
#   - etc/dropbear/authorized_keys  owner SSH keys (key-only root)
#   - etc/sysupgrade.conf           keeps the above across sysupgrade
#
# The image itself is built by the ff-bb-build app (build-app.nix),
# which refuses to run while target/profile or the Freifunk IP
# allocation in the data file are still null. This derivation only
# renders what is configured, so a bootstrap image (wizard on first
# boot) can be built from it for bring-up via SSH.
{
  lib,
  pkgs,
  nodeConfig ? null,
}:
let
  inherit (lib)
    concatStringsSep
    filterAttrs
    mapAttrsToList
    optionalString
    ;
  defaults = import ../../data/hosts/ff-bb/settings.nix { inherit lib; };
  cfg = lib.recursiveUpdate defaults (if nodeConfig == null then { } else nodeConfig);

  pow2 = n: builtins.foldl' (a: _: a * 2) 1 (lib.genList (_: null) n);
  octetsOf = ip: map lib.toInt (lib.splitString "." ip);
  intOfIp =
    ip:
    let
      o = octetsOf ip;
    in
    (builtins.elemAt o 0) * pow2 24
    + (builtins.elemAt o 1) * pow2 16
    + (builtins.elemAt o 2) * pow2 8
    + builtins.elemAt o 3;
  ipOfInt =
    n:
    concatStringsSep "." [
      (toString (builtins.div n (pow2 24)))
      (toString (builtins.div (lib.mod n (pow2 24)) (pow2 16)))
      (toString (builtins.div (lib.mod n (pow2 16)) (pow2 8)))
      (toString (lib.mod n 256))
    ];

  client =
    if cfg.clientNetwork == null then
      null
    else
      let
        parts = lib.splitString "/" cfg.clientNetwork;
        prefix = lib.toInt (builtins.elemAt parts 1);
        ipInt = intOfIp (builtins.elemAt parts 0);
        size = pow2 (32 - prefix);
        networkInt = ipInt - lib.mod ipInt size;
      in
      {
        inherit prefix;
        network = ipOfInt networkInt;
        netmask = ipOfInt (pow2 32 - size);
        routerIp = ipOfInt (networkInt + 1);
        dhcpLimit = size - 3;
      };

  configuredRadios = filterAttrs (_: r: r.meshIp != null) cfg.radios;
  anyRadio = configuredRadios != { };

  radioArms = concatStringsSep "" (
    mapAttrsToList (
      band: r:
      "        ${lib.removeSuffix "g" band}) chan='${toString r.channel}'; meship='${r.meshIp}'; mcast='${
                if band == "2g" then "6000" else "12000"
              }'${optionalString (r.txpower != null) " txpower='${toString r.txpower}'"} ;;\n"
    ) configuredRadios
  );

  shareKbit = m: toString (m * 1000);
  bandwidthSet = cfg.bandwidthUpMbps != null && cfg.bandwidthDownMbps != null;

  applyScript = pkgs.writeText "ff-bb-apply.sh" ''
    #!/bin/sh
    # ff-bb declarative config — GENERATED from
    # data/hosts/ff-bb/settings.nix by pkgs/ff-bb-firmware.
    # Do not edit on the device; edit the repo and rebuild:
    #   nix run .#ff-bb-build
    # Idempotent: safe to re-run (boot reconcile + on demand).

    add_once() {
      cur=$(uci -q get "$1" || true)
      case " $cur " in
        *" $2 "*) ;;
        *) uci add_list "$1=$2" ;;
      esac
    }

    find_zone() {
      for s in $(uci -q show firewall | sed -n 's/^firewall\.\([^.]*\)=zone/\1/p'); do
        if [ "$(uci -q get "firewall.$s.name" || true)" = "$1" ]; then
          printf '%s' "$s"
          return 0
        fi
      done
    }

    # --- system -----------------------------------------------------
    uci set 'system.@system[0].hostname=${cfg.hostname}'
    uci set 'system.@system[0].zonename=Europe/Berlin'
    uci set 'system.@system[0].timezone=CET-1CEST,M3.5.0,M10.5.0/3'
    uci set 'system.@system[0].cronloglevel=10'
    ${optionalString (cfg.location != null) "uci set 'system.@system[0].location=${cfg.location}'"}
    ${optionalString (cfg.location == null) "uci -q delete 'system.@system[0].location'"}
    ${optionalString (
      cfg.latitude != null
    ) "uci set 'system.@system[0].latitude=${toString cfg.latitude}'"}
    ${optionalString (cfg.latitude == null) "uci -q delete 'system.@system[0].latitude'"}
    ${optionalString (
      cfg.longitude != null
    ) "uci set 'system.@system[0].longitude=${toString cfg.longitude}'"}
    ${optionalString (cfg.longitude == null) "uci -q delete 'system.@system[0].longitude'"}
    ${optionalString (
      cfg.altitude != null
    ) "uci set 'system.@system[0].altitude=${toString cfg.altitude}'"}
    ${optionalString (cfg.altitude == null) "uci -q delete 'system.@system[0].altitude'"}

    # --- freifunk community + contact -------------------------------
    uci set 'freifunk.community=community'
    for k in name homepage ssid ssid_scheme mesh_network splash_network splash_prefix latitude longitude owm_api; do
      v=$(uci -q get "profile_berlin.profile.$k" || true)
      [ -n "$v" ] && uci set "freifunk.community.$k=$v"
    done
    uci set 'freifunk.community.name=berlin'
    ${optionalString (cfg.nodeName != null) "uci set 'freifunk.contact.nickname=${cfg.nodeName}'"}
    ${optionalString (cfg.nodeName == null) "uci -q delete 'freifunk.contact.nickname'"}
    ${optionalString (cfg.contactName != null) "uci set 'freifunk.contact.name=${cfg.contactName}'"}
    ${optionalString (cfg.contactName == null) "uci -q delete 'freifunk.contact.name'"}
    ${optionalString (cfg.contactMail != null) "uci set 'freifunk.contact.mail=${cfg.contactMail}'"}
    ${optionalString (cfg.contactMail == null) "uci -q delete 'freifunk.contact.mail'"}
    ${optionalString (cfg.location != null) "uci set 'freifunk.contact.location=${cfg.location}'"}
    ${optionalString (cfg.location == null) "uci -q delete 'freifunk.contact.location'"}

    # --- ffwizard markers (wizard must not re-run) -------------------
    uci set 'ffwizard.settings=settings'
    ${optionalString (anyRadio || client != null) "uci set 'ffwizard.settings.runbefore=true'"}
    uci set 'ffwizard.settings.sharenet=${if cfg.shareInternet then "1" else "0"}'
    uci set 'ffwizard.settings.ssid=${cfg.ssid}'
    ${optionalString (client != null) "uci set 'ffwizard.settings.dhcpmesh=${cfg.clientNetwork}'"}
    uci set 'ffwizard.settings.enableStats=1'
    ${optionalString bandwidthSet "uci set 'ffwizard.settings.usersBandwidthUp=${toString cfg.bandwidthUpMbps}'"}
    ${optionalString bandwidthSet "uci set 'ffwizard.settings.usersBandwidthDown=${toString cfg.bandwidthDownMbps}'"}

    # --- wireless mesh + AP, mesh network interfaces, olsrd ---------
    ${optionalString anyRadio ''
      zone_freifunk=$(find_zone freifunk)
      for s in $(uci -q show olsrd | sed -n 's/^olsrd\.\([^.]*\)=Interface$/\1/p; s/^olsrd\.\([^.]*\)=Hna4$/\1/p'); do
        uci -q delete "olsrd.$s"
      done
      for dev in $(uci -q show wireless | sed -n 's/^wireless\.\([A-Za-z0-9_]*\)=wifi-device/\1/p'); do
        idx=$(printf '%s' "$dev" | tr -cd '0-9')
        [ -n "$idx" ] || idx=0
        band=$(uci -q get "wireless.$dev.band" || true)
        curchan=$(uci -q get "wireless.$dev.channel" || echo 0)
        case "$band" in
          *5g* | *a*) pre=5 ;;
          *2g*) pre=2 ;;
          *) if [ "$curchan" -gt 14 ] 2>/dev/null; then pre=5; else pre=2; fi ;;
        esac
        chan=""; meship=""; mcast=""; txpower=""
        case "$pre" in
      ${radioArms}        *) ;;
        esac
        if [ -z "$meship" ]; then
          uci set "wireless.$dev.disabled=1"
          continue
        fi
        hnif=$(printf '%s' "$dev" | sed -e 's/radio/wireless/' -e 's/wlan/wireless/' -e 's/wifi/wireless/' -e 's/wl/wireless/')
        for s in $(uci -q show wireless | sed -n 's/^wireless\.\([^.]*\)=wifi-iface/\1/p'); do
          if [ "$(uci -q get "wireless.$s.device" || true)" = "$dev" ]; then
            uci -q delete "wireless.$s"
          fi
        done
        uci set "wireless.$dev.disabled=0"
        uci set "wireless.$dev.channel=$chan"
        uci set "wireless.$dev.htmode=HT20"
        if [ "$chan" -ge 52 ] && [ "$chan" -le 140 ]; then
          uci set "wireless.$dev.doth=1"
        else
          uci set "wireless.$dev.doth=0"
        fi
        if [ "$chan" -ge 100 ] && [ "$chan" -le 140 ]; then
          uci set "wireless.$dev.chanlist=100 104 108 112 116 120 124 128 132 136 140"
        fi
        [ -n "$txpower" ] && uci set "wireless.$dev.txpower=$txpower"
        mesh_id=$(uci -q get 'profile_berlin.wifi_iface_80211s.mesh_id' || echo 'Mesh-Freifunk-Berlin')
        meshsec="wlan''${idx}_80211s_''${pre}"
        uci set "wireless.$meshsec=wifi-iface"
        uci set "wireless.$meshsec.device=$dev"
        uci set "wireless.$meshsec.mode=80211s"
        uci set "wireless.$meshsec.network=$hnif"
        uci set "wireless.$meshsec.ifname=wlan''${idx}-80211s-''${pre}"
        uci set "wireless.$meshsec.mesh_id=$mesh_id"
        uci set "wireless.$meshsec.mcast_rate=$mcast"
        uci set "wireless.$meshsec.disabled=0"
        apsec="wlan''${idx}_dhcp_''${pre}"
        uci set "wireless.$apsec=wifi-iface"
        uci set "wireless.$apsec.device=$dev"
        uci set "wireless.$apsec.mode=ap"
        uci set "wireless.$apsec.encryption=none"
        uci set "wireless.$apsec.network=dhcp"
        uci set "wireless.$apsec.ifname=wlan''${idx}-dhcp-''${pre}"
        uci set "wireless.$apsec.ssid=${cfg.ssid}"
        uci set "wireless.$apsec.disabled=0"
        uci set "network.$hnif=interface"
        uci set "network.$hnif.proto=static"
        uci set "network.$hnif.ipaddr=$meship"
        uci set "network.$hnif.netmask=255.255.255.255"
        uci set "network.$hnif.ip6assign=64"
        [ -n "$zone_freifunk" ] && add_once "firewall.$zone_freifunk.network" "$hnif"
        oi=$(uci add olsrd Interface)
        uci set "olsrd.$oi.interface=$hnif"
        uci set "olsrd.$oi.ignore=0"
        uci set "ffwizard.settings.meship_$dev=$meship"
        uci set "ffwizard.settings.meshmode_$dev=80211s"
      done
    ''}

    # --- client (dhcp) network --------------------------------------
    ${optionalString (client != null) ''
      lan_dev=$(uci -q get 'network.lan.device' || true)
      [ -n "$lan_dev" ] || lan_dev=$(uci -q get 'network.dhcp.device' || true)
      lan_mac=$(uci -q get 'network.lan.macaddr' || true)
      [ -n "$lan_mac" ] || lan_mac=$(uci -q get 'network.dhcp.macaddr' || true)
      if [ -n "$lan_dev" ]; then
        for s in $(uci -q show network | sed -n 's/^network\.\([^.]*\)=device/\1/p'); do
          if [ "$(uci -q get "network.$s.name" || true)" = "$lan_dev" ]; then
            uci set "network.$s.name=br-dhcp"
          fi
        done
      fi
      uci set 'network.dhcp=interface'
      uci set 'network.dhcp.proto=static'
      [ -n "$lan_dev" ] && uci set 'network.dhcp.device=br-dhcp'
      uci set 'network.dhcp.ipaddr=${client.routerIp}'
      uci set 'network.dhcp.netmask=${client.netmask}'
      uci set 'network.dhcp.ip6assign=64'
      [ -n "$lan_mac" ] && uci set "network.dhcp.macaddr=$lan_mac"
      uci -q delete 'network.lan'
      uci -q delete 'dhcp.lan'
      uci set 'dhcp.dhcp=dhcp'
      uci set 'dhcp.dhcp.interface=dhcp'
      uci set 'dhcp.dhcp.force=1'
      uci set 'dhcp.dhcp.ignore=0'
      uci set 'dhcp.dhcp.leasetime=5m'
      uci set 'dhcp.dhcp.start=2'
      uci set 'dhcp.dhcp.limit=${toString client.dhcpLimit}'
      uci set 'dhcp.dhcp.dhcpv6=server'
      uci set 'dhcp.dhcp.ra=server'
      uci -q delete 'dhcp.dhcp.dhcp_option'
      uci add_list 'dhcp.dhcp.dhcp_option=119,ff'
      uci set 'dhcp.frei_funk.ip=${client.routerIp}'
      uci -q delete 'network.loopback.dns'
      for d in $(uci -q get 'profile_berlin.interface.dns' || true); do
        uci add_list "network.loopback.dns=$d"
      done
      hna=$(uci add olsrd Hna4)
      uci set "olsrd.$hna.netaddr=${client.network}"
      uci set "olsrd.$hna.netmask=${client.netmask}"
      zone_freifunk=$(find_zone freifunk)
      [ -n "$zone_freifunk" ] && add_once "firewall.$zone_freifunk.network" dhcp
    ''}

    # --- uplink / QoS / SmartGateway --------------------------------
    ${optionalString cfg.shareInternet ''
      [ -f /etc/config/network ] && uci -q get 'network.ffuplink' >/dev/null && uci set 'network.ffuplink.disabled=0'
    ''}
    ${optionalString (!cfg.shareInternet) ''
      [ -f /etc/config/network ] && uci -q get 'network.ffuplink' >/dev/null && uci set 'network.ffuplink.disabled=1'
    ''}
    ${optionalString (cfg.shareInternet && bandwidthSet) ''
      uci set 'qos.ffuplink=interface'
      uci set 'qos.ffuplink.enabled=1'
      uci set 'qos.ffuplink.classgroup=Default'
      uci set 'qos.ffuplink.upload=${shareKbit cfg.bandwidthUpMbps}'
      uci set 'qos.ffuplink.download=${shareKbit cfg.bandwidthDownMbps}'
      olsrd_main=$(uci -q show olsrd | sed -n 's/^olsrd\.\([^.]*\)=olsrd$/\1/p' | head -n 1)
      if [ -n "$olsrd_main" ]; then
        uci set "olsrd.$olsrd_main.SmartGatewaySpeed=${shareKbit cfg.bandwidthUpMbps} ${shareKbit cfg.bandwidthDownMbps}"
        uci set "olsrd.$olsrd_main.SmartGatewayUplink=both"
      fi
    ''}

    # --- commit + enable boot reconcile -----------------------------
    for c in system freifunk ffwizard wireless network dhcp firewall olsrd qos; do
      [ -f "/etc/config/$c" ] && uci commit "$c"
    done
    [ -x /etc/init.d/ff-bb ] && /etc/init.d/ff-bb enable 2>/dev/null || true
    logger -t ff-bb 'declarative config applied' || true
  '';

  initScript = pkgs.writeText "ff-bb.init" ''
    #!/bin/sh /etc/rc.common
    # ff-bb boot reconcile — GENERATED by pkgs/ff-bb-firmware.
    START=99

    boot() {
      /usr/lib/ff-bb/apply.sh
      for s in network dnsmasq olsrd tunneldigger; do
        [ -x "/etc/init.d/$s" ] && "/etc/init.d/$s" reload >/dev/null 2>&1 || true
      done
      command -v wifi >/dev/null 2>&1 && wifi reload >/dev/null 2>&1 || true
      [ -x /etc/init.d/qos ] && /etc/init.d/qos reload >/dev/null 2>&1 || true
    }

    start() {
      boot
    }
  '';
in
pkgs.runCommand "ff-bb-overlay"
  {
    passthru = {
      inherit cfg applyScript;
    };
    nativeBuildInputs = [ pkgs.busybox ];
    meta = {
      description = "Declarative Falter overlay for Freifunk node ff-bb";
      mainProgram = "true";
    };
  }
  ''
    set -euo pipefail
    busybox sh -n ${applyScript}
    busybox sh -n ${initScript}
    mkdir -p $out/etc/uci-defaults $out/usr/lib/ff-bb $out/etc/init.d $out/etc/dropbear
    install -Dm755 ${applyScript} $out/etc/uci-defaults/zz99-ff-bb
    install -Dm755 ${applyScript} $out/usr/lib/ff-bb/apply.sh
    install -Dm755 ${initScript} $out/etc/init.d/ff-bb
    ${optionalString (cfg.sshKeys != [ ]) ''
      cat >$out/etc/dropbear/authorized_keys <<'EOF'
      ${concatStringsSep "\n" cfg.sshKeys}
      EOF
      chmod 600 $out/etc/dropbear/authorized_keys
    ''}
    cat >$out/etc/sysupgrade.conf <<'EOF'
    /usr/lib/ff-bb/apply.sh
    /etc/init.d/ff-bb
    EOF
    ${optionalString (
      cfg.sshKeys != [ ]
    ) "echo '/etc/dropbear/authorized_keys' >>$out/etc/sysupgrade.conf"}
  ''
