# Declarative management of the Aruba AP515 (Instant) access point.
#
# The desired AP state (RADIUS server profile, SSID profiles, ARM radio
# settings, optional uplink wired-port trunk) is declared as typed
# `lucy.services.ap515.*` options in Nix
# (concrete homelab values: data/hosts/mireo/services.nix). This module
# renders the Aruba Instant CLI configuration from the options at
# evaluation time and applies it to the AP over the Instant web API
# (swarm.cgi) from a oneshot service on this host -- on boot and then
# every `applyInterval`, so configuration drift on the AP is corrected
# (desired-state reconciliation).
#
# Secrets never enter the Nix store: the generated CLI contains only
# placeholders (__AP515_RADIUS_SECRET__, __AP515_PSK_<index>__), which
# the apply script substitutes from systemd credentials (sops keys,
# see the *SopsKey options) into a private tmpfs copy at apply time.
# Passwords are never logged (responses are redacted before printing).
#
# Prerequisites:
# - The AP admin password stored in sops must match the AP itself;
#   otherwise the apply service fails loudly at login. Set a known
#   admin password on the AP once, store it under
#   `radius/ap515-admin-pw`, done.
# - For PSK SSIDs managed with a passphrase, store the current WLAN
#   passphrase in sops and reference it via passphraseSopsKey; with
#   null the AP-side passphrase is left untouched.
#
# Preview without touching the AP: set `dryRun = true` (the unit then
# only prints the generated CLI with placeholders) and redeploy, or
# inspect the generated file referenced by the unit script.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    types
    mkOption
    mkEnableOption
    mkIf
    concatMapStringsSep
    imap0
    optionalString
    ;
  inherit (import ../../lib/types.nix { inherit lib; }) ipv4;

  cfg = config.lucy.services.ap515;

  # Aruba CLI quoting (from the Instant UI's own command generation):
  # bare token when possible, double-quoted otherwise.
  enquote = s: if builtins.match "[A-Za-z0-9_.-]+" s != null then s else ''"${s}"'';
  boolCmd = name: enabled: if enabled then name else "no ${name}";
  joinComma = xs: concatMapStringsSep "," toString xs;

  # Mirrors the Instant UI's auth-server getCMD (firmware 8.13 JS):
  # `no radsec` (only emitted for non-RadSec servers), timeout and
  # retry-count always sent. The AP accepts the flag names as input;
  # `show running-config` omits them when they hold the defaults.
  radiusCli = ''
    wlan auth-server ${enquote cfg.radiusServer.name}
    ip ${cfg.radiusServer.host}
    no radsec
    port ${toString cfg.radiusServer.port}
    acctport ${toString cfg.radiusServer.acctPort}
    timeout ${toString cfg.radiusServer.timeout}
    retry-count ${toString cfg.radiusServer.retryCount}
    key __AP515_RADIUS_SECRET__
    exit
  '';

  # The `no *-disable` / `high-efficiency-enable` lines follow the
  # Instant UI's SSID getCMD (firmware 8.13) and lock in the
  # 802.11n/ac/ax throughput features (firmware defaults) so drift
  # on the AP cannot silently turn WiFi 6 off.
  ssidCli = i: s: ''
    wlan ssid-profile ${enquote s.profile}
    essid ${enquote s.essid}
    ${if s.enable then "enable" else "disable"}
    type employee
    opmode ${
      if s.type == "enterprise" then
        "wpa2-aes"
      else if s.type == "encrypted" then
        "wpa2-psk-aes"
      else
        # Open SSID (Instant UI "no encryption" -> mode "opensystem").
        "opensystem"
    }
    ${
      optionalString (
        s.type == "enterprise" && s.authServer != null
      ) "auth-server ${enquote s.authServer}\n"
    }${
      # Quoted like the UI's enquote(passphrase); the placeholder is
      # substituted with the plaintext passphrase at apply time.
      optionalString (
        s.type == "encrypted" && s.passphraseSopsKey != null
      ) "wpa-passphrase \"__AP515_PSK_${toString i}__\"\n"
    }${optionalString (s.gMinTxRate != null) "g-min-tx-rate ${toString s.gMinTxRate}\n"}${
      optionalString (s.aMinTxRate != null) "a-min-tx-rate ${toString s.aMinTxRate}\n"
    }${optionalString (s.vlan != null) "vlan ${toString s.vlan}\n"}rf-band ${s.rfBand}
    ${boolCmd "dot11k" s.dot11k}
    ${boolCmd "dot11v" s.dot11v}
    ${boolCmd "dot11r" s.dot11r}
    ${if s.dot11r then "mdid ${toString s.mdid}" else "no mdid"}
    no high-throughput-disable
    no very-high-throughput-disable
    high-efficiency-enable
    exit
  '';

  # ARM block, mirroring the Instant UI's ARM getCMD on firmware
  # 8.13 (`arm \n...\nexit`): the radio commands only exist inside
  # the `arm` context -- at top level the AP rejects them. Input
  # command names are `band-steering`/`air-time-fairness` (the UI
  # sends those; `show running-config` prints the `-mode` aliases).
  # `no g-channels`/`no a-channels` = ARM picks channels freely
  # (no whitelist; the firmware default, absent from running-config).
  # 80 MHz needs a wide 5/6 GHz band, 160 MHz additionally needs
  # 80 MHz support -- same gating as the UI's wide-bands logic.
  wideBandValues = lib.sort builtins.lessThan cfg.radio.wideBands;
  wideBands =
    if wideBandValues == [ ] then
      "none"
    else if
      wideBandValues == [
        "24ghz"
        "5ghz"
        "6ghz"
      ]
    then
      "all"
    else
      joinComma wideBandValues;
  support80mhz =
    cfg.radio.support80mhz && lib.any (b: b == "5ghz" || b == "6ghz") cfg.radio.wideBands;

  radioCli = ''
    arm
    ${
      if cfg.radio.gChannels == null then
        "no g-channels"
      else
        "g-channels ${joinComma cfg.radio.gChannels}"
    }
    ${
      if cfg.radio.aChannels == null then
        "no a-channels"
      else
        "a-channels ${joinComma cfg.radio.aChannels}"
    }
    band-steering ${cfg.radio.bandSteering}
    min-tx-power ${toString cfg.radio.minTxPower}
    max-tx-power ${toString cfg.radio.maxTxPower}
    air-time-fairness ${cfg.radio.airTimeFairness}
    ${boolCmd "client-aware" cfg.radio.clientAware}
    ${boolCmd "scanning" cfg.radio.scanning}
    ${boolCmd "client-match" cfg.radio.clientMatch}
    wide-bands ${wideBands}
    ${boolCmd "80mhz-support" support80mhz}
    ${boolCmd "160mhz-support" (cfg.radio.support160mhz && support80mhz)}
    exit
  '';

  # Uplink trunk (wired-port-profile + enet<port>-port-profile
  # assignment, firmware 8.13 UI getCMD): native VLAN = untagged
  # homelab leg (AP management + SSIDs without `vlan`), tagged
  # VLANs = SSID `vlan` legs. Only emitted with wiredPort.enable --
  # otherwise the firmware default port profile stays untouched.
  wiredPortCli = optionalString cfg.wiredPort.enable ''
    wired-port-profile ${enquote cfg.wiredPort.profile}
    type employee
    switchport-mode trunk
    native-vlan ${toString cfg.wiredPort.nativeVlan}
    allowed-vlan ${
      if cfg.wiredPort.allowedVlans == [ ] then "all" else joinComma cfg.wiredPort.allowedVlans
    }
    exit
    enet${toString cfg.wiredPort.port}-port-profile ${enquote cfg.wiredPort.profile}
  '';

  # Optional second (downlink/pass-through) ethernet port profile:
  # access mode on one VLAN (native-vlan <vlan>, allowed-vlan all),
  # e.g. a device hanging off the AP's free port whose untagged
  # segment must join the SSID `vlan` leg without a trunk on the
  # uplink. Emitted only with wiredPort.downlink.enable.
  downlinkPortCli = optionalString cfg.wiredPort.downlink.enable ''
    wired-port-profile ${enquote cfg.wiredPort.downlink.profile}
    type employee
    switchport-mode access
    native-vlan ${toString cfg.wiredPort.downlink.vlan}
    allowed-vlan all
    exit
    enet${toString cfg.wiredPort.downlink.port}-port-profile ${enquote cfg.wiredPort.downlink.profile}
  '';

  generatedCli = pkgs.writeText "ap515.instant" (
    radiusCli
    + lib.concatStringsSep "\n" (imap0 ssidCli cfg.ssids)
    + wiredPortCli
    + downlinkPortCli
    + radioCli
  );

  pskSopsKeys = lib.unique (lib.filter (k: k != null) (map (s: s.passphraseSopsKey) cfg.ssids));
  pskCredentials = lib.filter (c: c != "") (
    imap0 (
      i: s:
      optionalString (s.passphraseSopsKey != null) "psk-${toString i}:/run/secrets/${s.passphraseSopsKey}"
    ) cfg.ssids
  );
  loadCredentials = [
    "admin-password:/run/secrets/${cfg.adminPasswordSopsKey}"
    "radius-secret:/run/secrets/${cfg.radiusSopsKey}"
  ]
  ++ pskCredentials;

  ssid = types.submodule {
    options = {
      profile = mkOption {
        type = types.nonEmptyStr;
        description = "Instant ssid-profile name on the AP.";
      };
      essid = mkOption {
        type = types.nonEmptyStr;
        description = "Broadcast ESSID.";
      };
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Whether the profile is enabled on the AP.";
      };
      type = mkOption {
        type = types.enum [
          "enterprise"
          "encrypted"
          "open"
        ];
        description = ''
          enterprise = WPA2-AES with 802.1X against the declared
          authServer; encrypted = WPA2-PSK with passphraseSopsKey;
          open = no encryption (opmode opensystem, neither
          authServer nor passphrase).
        '';
      };
      vlan = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = ''
          Static 802.1Q VLAN ID for this SSID's clients (Instant
          `vlan <id>`; clients leave the AP uplink tagged with it).
          Requires the wiredPort trunk to allow the VLAN. null
          emits no line (clients land untagged on the native
          VLAN, firmware default).
        '';
      };
      authServer = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "wlan auth-server profile name (enterprise SSIDs).";
      };
      passphraseSopsKey = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          sops key holding the WPA passphrase (encrypted SSIDs only;
          the secret value is substituted into the generated CLI at
          apply time, never stored in the Nix store). null leaves the
          AP-side passphrase untouched.
        '';
      };
      rfBand = mkOption {
        type = types.enum [
          "all"
          "a"
          "g"
        ];
        default = "all";
        description = "rf-band for the SSID (Instant CLI values).";
      };
      dot11k = mkOption {
        type = types.bool;
        default = true;
        description = "802.11k neighbor/resource reports.";
      };
      dot11v = mkOption {
        type = types.bool;
        default = true;
        description = "802.11v BSS transition management.";
      };
      dot11r = mkOption {
        type = types.bool;
        default = false;
        description = "802.11r fast transition (needs mdid; clients must support FT).";
      };
      mdid = mkOption {
        type = types.int;
        default = 1;
        description = "Mobility domain ID for 802.11r (only emitted with dot11r).";
      };
      gMinTxRate = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = ''
          Minimum 2.4 GHz TX rate in Mbit/s (g-min-tx-rate; the
          Instant UI offers 1,2,5,6,9,11,12,18,24,36,48,54).
          Raising it above the firmware default 1 drops legacy
          low rates from the basic rate set, whose airtime would
          otherwise throttle the cell. null emits no line (the
          AP-side value is left untouched).
        '';
      };
      aMinTxRate = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = ''
          Minimum 5 GHz TX rate in Mbit/s (a-min-tx-rate; the
          Instant UI offers 6,9,11,12,18,24,36,48,54; firmware
          default 6). null emits no line (AP-side value untouched).
        '';
      };
    };
  };

  radio = types.submodule {
    options = {
      gChannels = mkOption {
        type = types.nullOr (types.listOf types.int);
        default = null;
        description = ''
          ARM custom 2.4 GHz channel whitelist (g-channels);
          null = `no g-channels` (ARM chooses freely, firmware default).
        '';
      };
      aChannels = mkOption {
        type = types.nullOr (types.listOf types.int);
        default = null;
        description = ''
          ARM custom 5 GHz channel whitelist (a-channels);
          null = `no a-channels` (ARM chooses freely, firmware default).
        '';
      };
      wideBands = mkOption {
        type = types.listOf (
          types.enum [
            "24ghz"
            "5ghz"
            "6ghz"
          ]
        );
        default = [
          "5ghz"
        ];
        description = "Bands allowed to use wide channels (wide-bands); empty = none.";
      };
      support80mhz = mkOption {
        type = types.bool;
        default = true;
        description = "Allow 80 MHz channels on 5 GHz (80mhz-support).";
      };
      support160mhz = mkOption {
        type = types.bool;
        default = false;
        description = "Allow 160 MHz channels (160mhz-support).";
      };
      bandSteering = mkOption {
        type = types.enum [
          "disable"
          "prefer-5ghz"
          "force-5ghz"
          "prefer-higher-band"
          "force-6ghz"
          "balance-bands"
        ];
        default = "prefer-higher-band";
        description = ''
          ARM band steering mode (band-steering; running-config
          prints band-steering-mode). Default matches the AP515's
          firmware state (backup 8.13.3).
        '';
      };
      airTimeFairness = mkOption {
        type = types.enum [
          "default-access"
          "fair-access"
          "preferred-access"
        ];
        default = "default-access";
        description = "ARM airtime fairness mode (air-time-fairness).";
      };
      minTxPower = mkOption {
        type = types.int;
        default = 9;
        description = "ARM minimum TX power (dBm), as in the AP's running-config.";
      };
      maxTxPower = mkOption {
        type = types.int;
        default = 127;
        description = "ARM maximum TX power (dBm; 127 = firmware unrestricted sentinel).";
      };
      clientAware = mkOption {
        type = types.bool;
        default = true;
        description = "ARM client-aware mode (avoid weak-client channels).";
      };
      scanning = mkOption {
        type = types.bool;
        default = true;
        description = "ARM background scanning (scanning).";
      };
      clientMatch = mkOption {
        type = types.bool;
        default = true;
        description = ''
          ARM ClientMatch (client-match): steer sticky clients
          (e.g. still clinging to 2.4 GHz) to the better band/radio.
        '';
      };
    };
  };

  wiredPort = types.submodule {
    options = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Render the uplink wired-port profile and assign it to
          enet<port>. false leaves the firmware default port
          profile untouched.
        '';
      };
      profile = mkOption {
        type = types.nonEmptyStr;
        default = "trunk-homelab-freifunk";
        description = "wired-port-profile name rendered on the AP.";
      };
      port = mkOption {
        type = types.int;
        default = 0;
        description = "AP ethernet port index (enet<port>-port-profile; AP515 single uplink = 0).";
      };
      nativeVlan = mkOption {
        type = types.int;
        default = 1;
        description = "Untagged VLAN on the uplink (native-vlan): AP management + SSIDs without `vlan`.";
      };
      allowedVlans = mkOption {
        type = types.listOf types.int;
        default = [ ];
        description = ''
          Tagged VLANs trunked on the uplink (allowed-vlan,
          comma-separated); empty = allowed-vlan all.
        '';
      };
      downlink = mkOption {
        type = downlinkPort;
        default = { };
        description = ''
          Optional second ethernet port (AP515 pass-through port)
          as access port on a single VLAN.
        '';
      };
    };
  };

  downlinkPort = types.submodule {
    options = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = "Render profile and assign enet<port> to it; false leaves firmware default untouched.";
      };
      profile = mkOption {
        type = types.nonEmptyStr;
        default = "freifunk-lan";
        description = "wired-port-profile name for the downlink port.";
      };
      port = mkOption {
        type = types.int;
        default = 1;
        description = "AP ethernet port index (enet<port>-port-profile; AP515 second port = 1).";
      };
      vlan = mkOption {
        type = types.int;
        default = 40;
        description = "Access VLAN (native-vlan) for untagged frames on this port.";
      };
    };
  };

  radiusServer = types.submodule {
    options = {
      name = mkOption {
        type = types.nonEmptyStr;
        default = "nix2twink-radius";
        description = "wlan auth-server profile name on the AP.";
      };
      host = mkOption {
        type = ipv4;
        default = "10.8.0.37";
        description = "RADIUS server IPv4 (the radius microVM).";
      };
      port = mkOption {
        type = types.port;
        default = 1812;
        description = "RADIUS authentication port.";
      };
      acctPort = mkOption {
        type = types.port;
        default = 1813;
        description = "RADIUS accounting port.";
      };
      timeout = mkOption {
        type = types.int;
        default = 5;
        description = "RADIUS request timeout (seconds).";
      };
      retryCount = mkOption {
        type = types.int;
        default = 3;
        description = "RADIUS retries before giving up.";
      };
    };
  };
in
{
  options.lucy.services.ap515 = {
    enable = mkEnableOption "declarative Aruba AP515 (Instant) management";
    ipAddress = mkOption {
      type = ipv4;
      default = "10.8.0.141";
      description = "AP management IPv4 (Instant UI/API on https :4343).";
    };
    adminUser = mkOption {
      type = types.str;
      default = "admin";
      description = "Instant admin user for the swarm.cgi login.";
    };
    adminPasswordSopsKey = mkOption {
      type = types.str;
      default = "radius/ap515-admin-pw";
      description = "sops key with the AP admin password (must match the AP).";
    };
    radiusSopsKey = mkOption {
      type = types.str;
      default = "radius/ap515-secret";
      description = "sops key with the RADIUS shared secret for the AP.";
    };
    radiusServer = mkOption {
      type = radiusServer;
      default = { };
      description = "wlan auth-server profile rendered on the AP.";
    };
    ssids = mkOption {
      type = types.listOf ssid;
      default = [ ];
      description = "SSID profiles rendered on the AP (edited in place by profile name).";
    };
    radio = mkOption {
      type = radio;
      default = { };
      description = "ARM radio settings rendered on the AP.";
    };
    wiredPort = mkOption {
      type = wiredPort;
      default = { };
      description = "AP uplink wired-port trunk profile rendered on the AP.";
    };
    applyInterval = mkOption {
      type = types.str;
      default = "30min";
      description = "Drift-correction interval (systemd timer OnUnitActiveSec).";
    };
    dryRun = mkOption {
      type = types.bool;
      default = false;
      description = "Only print the generated CLI (placeholders, no secrets) instead of applying.";
    };
  };

  config = mkIf cfg.enable {
    sops.secrets = {
      "${cfg.adminPasswordSopsKey}" = { };
      "${cfg.radiusSopsKey}" = { };
    }
    // lib.listToAttrs (map (k: lib.nameValuePair k { }) pskSopsKeys);

    systemd.services.ap515-apply = {
      description = "Apply declarative Aruba AP515 configuration";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        # Writable workdir for the substituted config copy even under
        # ProtectSystem=strict (which mounts /run read-only).
        RuntimeDirectory = "ap515";
        LoadCredential = loadCredentials;
        Environment = lib.optional cfg.dryRun "AP515_DRY_RUN=1";
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        NoNewPrivileges = true;
        UMask = "0077";
      };
      path = with pkgs; [
        coreutils
        curl
        gnugrep
        gnused
      ];
      script = ''
        set -euo pipefail
        AP="https://${cfg.ipAddress}:4343"
        CRED=/run/credentials/ap515-apply.service
        RUN=/run/ap515
        install -d -m 0700 "$RUN"
        trap 'rm -rf "$RUN"/* 2>/dev/null || true' EXIT

        if [ "''${AP515_DRY_RUN:-}" = "1" ]; then
          echo "ap515-apply: dry-run, desired Instant config (secrets are placeholders):"
          cat ${generatedCli}
          exit 0
        fi

        # Substitute secrets into a private tmpfs copy; the store file
        # contains placeholders only and the copy is removed on exit.
        esc() { printf '%s' "$1" | sed 's/[|&\\]/\\&/g'; }
        SCRIPT="$RUN/config.txt"
        sed -e "s|__AP515_RADIUS_SECRET__|$(esc "$(cat "$CRED/radius-secret")")|" \
          ${generatedCli} > "$SCRIPT"
        for cred in "$CRED"/psk-*; do
          [ -e "$cred" ] || continue
          idx=''${cred##*-}
          sed -i "s|__AP515_PSK_''${idx}__|$(esc "$(cat "$cred")")|g" "$SCRIPT"
        done
        chmod 0600 "$SCRIPT"

        redact() {
          local out="$1" f s
          for f in "$CRED"/*; do
            s=$(cat "$f")
            [ -n "$s" ] && out=''${out//"$s"/<redacted>}
          done
          printf '%s' "$out"
        }
        fail() {
          echo "ap515-apply: $1" >&2
          if [ -n "''${2:-}" ]; then
            printf '%s\n' "$(redact "$2")" | head -c 2000 >&2
          fi
          exit 1
        }

        # The AP closes swarm.cgi responses with RST instead of FIN:
        # curl exits 56 (recv error) even when the full XML body was
        # received. Judge by the body, not the transport exit code.
        resp=$(curl -sk -m 20 -X POST \
          --data-urlencode "opcode=login" \
          --data-urlencode "user=${cfg.adminUser}" \
          --data-urlencode "passwd=$(cat "$CRED/admin-password")" \
          --data-urlencode "ip=127.0.0.1" \
          --data-urlencode "refresh=false" \
          "$AP/swarm.cgi" 2>/dev/null) || true
        [ -n "$resp" ] || fail "login request failed (AP unreachable at $AP?)"
        # Firmware 8.13 login response carries the session id as
        # <data name="sid" pn="true">…</data> (plus type=Admin);
        # older firmwares use a plain <sid> element. Accept both.
        # A wrong password yields an empty <re></re> with neither.
        sid=$(printf '%s' "$resp" | sed -n -e 's/.*<data name="sid"[^>]*>\([^<]*\)<\/data>.*/\1/p' -e 's/.*<sid>\([^<]*\)<\/sid>.*/\1/p' | head -n 1)
        [ -n "$sid" ] || fail "AP login failed for user ${cfg.adminUser} (sops key ${cfg.adminPasswordSopsKey} does not match the AP?)"
        logout() {
          curl -sk -m 10 -X POST --data-urlencode "opcode=logout" \
            --data-urlencode "sid=$sid" --data-urlencode "ip=127.0.0.1" \
            "$AP/swarm.cgi" >/dev/null 2>&1 || true
        }
        trap 'logout; rm -rf "$RUN"/* 2>/dev/null || true' EXIT

        resp=$(curl -sk -m 120 -X POST \
          --data-urlencode "opcode=config" \
          --data-urlencode "sid=$sid" \
          --data-urlencode "ip=127.0.0.1" \
          --data-urlencode "refresh=false" \
          --data-urlencode "nocache=$RANDOM$RANDOM" \
          --data-urlencode "cmd@$SCRIPT" \
          "$AP/swarm.cgi" 2>/dev/null) || true
        [ -n "$resp" ] || fail "config push request failed (no response from AP)"
        case "$resp" in
          *"<error>"*|*"Invalid Session"*)
            fail "AP rejected the configuration push" "$resp" ;;
        esac

        # Verify every declared ESSID is present after the push.
        show_resp=$(curl -sk -m 20 -G \
          --data-urlencode "opcode=show" \
          --data-urlencode "cmd=show network" \
          --data-urlencode "sid=$sid" \
          --data-urlencode "ip=127.0.0.1" \
          --data-urlencode "refresh=false" \
          --data-urlencode "nocache=$RANDOM$RANDOM" \
          "$AP/swarm.cgi" 2>/dev/null) || true
        [ -n "$show_resp" ] || fail "verification request failed (no response from AP)"
        essids=(${concatMapStringsSep " " (s: lib.escapeShellArg s.essid) cfg.ssids})
        for essid in "''${essids[@]}"; do
          printf '%s' "$show_resp" | grep -q -- "$essid" \
            || fail "verification failed: ESSID $essid missing after apply" "$show_resp"
        done
        echo "ap515-apply: declarative config applied to ${cfg.ipAddress} and verified"
      '';
    };

    systemd.timers.ap515-apply = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # OnActiveSec (from timer start), NOT OnBootSec: activation
        # restarts this timer on every switch, and with OnBootSec the
        # boot-relative trigger is long past -> fires instantly during
        # switch-to-configuration -> a failed apply (AP unreachable /
        # sops pw mismatch) fails the whole switch (exit 4) and
        # deploy-rs rolls back. 2min after timer start keeps the
        # boot behaviour and clears the activation window.
        OnActiveSec = "2min";
        OnUnitActiveSec = cfg.applyInterval;
        RandomizedDelaySec = "30s";
        Unit = "ap515-apply.service";
      };
    };
  };
}
