# Declarative management of the Aruba AP515 (Instant) access point.
#
# The desired AP state (RADIUS server profile, SSID profiles, ARM radio
# settings) is declared as typed `lucy.services.ap515.*` options in Nix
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

  radiusCli = ''
    wlan auth-server ${enquote cfg.radiusServer.name}
    ip ${cfg.radiusServer.host}
    port ${toString cfg.radiusServer.port}
    acctport ${toString cfg.radiusServer.acctPort}
    timeout ${toString cfg.radiusServer.timeout}
    retry-count ${toString cfg.radiusServer.retryCount}
    key __AP515_RADIUS_SECRET__
    exit
  '';

  ssidCli = i: s: ''
    wlan ssid-profile ${enquote s.profile}
    essid ${enquote s.essid}
    ${if s.enable then "enable" else "disable"}
    type employee
    opmode ${if s.type == "enterprise" then "wpa2-aes" else "wpa2-psk-aes"}
    ${
      optionalString (
        s.type == "enterprise" && s.authServer != null
      ) "auth-server ${enquote s.authServer}\n"
    }${
      optionalString (
        s.type == "encrypted" && s.passphraseSopsKey != null
      ) "wpa-passphrase __AP515_PSK_${toString i}__\n"
    }rf-band ${s.rfBand}
    ${boolCmd "dot11k" s.dot11k}
    ${boolCmd "dot11v" s.dot11v}
    ${boolCmd "dot11r" s.dot11r}
    ${optionalString s.dot11r "mdid ${toString s.mdid}\n"}exit
  '';

  radioCli = ''
    g-channels ${joinComma cfg.radio.gChannels}
    a-channels ${joinComma cfg.radio.aChannels}
    wide-bands ${if cfg.radio.wideBands == [ ] then "none" else joinComma cfg.radio.wideBands}
    ${boolCmd "80mhz-support" cfg.radio.support80mhz}
    ${boolCmd "160mhz-support" cfg.radio.support160mhz}
    band-steering ${cfg.radio.bandSteering}
    air-time-fairness ${cfg.radio.airTimeFairness}
    min-tx-power ${toString cfg.radio.minTxPower}
    max-tx-power ${toString cfg.radio.maxTxPower}
    ${boolCmd "client-aware" cfg.radio.clientAware}
  '';

  generatedCli = pkgs.writeText "ap515.instant" (
    radiusCli + lib.concatStringsSep "\n" (imap0 ssidCli cfg.ssids) + radioCli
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
        ];
        description = ''
          enterprise = WPA2-AES with 802.1X against the declared
          authServer; encrypted = WPA2-PSK with passphraseSopsKey.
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
    };
  };

  radio = types.submodule {
    options = {
      gChannels = mkOption {
        type = types.listOf types.int;
        default = [
          1
        ];
        description = "ARM allowed 2.4 GHz channels (g-channels).";
      };
      aChannels = mkOption {
        type = types.listOf types.int;
        default = [
          149
        ];
        description = "ARM allowed 5 GHz channels (a-channels).";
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
        default = "prefer-5ghz";
        description = "ARM band steering mode.";
      };
      airTimeFairness = mkOption {
        type = types.enum [
          "default-access"
          "fair-access"
          "preferred-access"
        ];
        default = "fair-access";
        description = "ARM airtime fairness mode.";
      };
      minTxPower = mkOption {
        type = types.int;
        default = 12;
        description = "ARM minimum TX power (dBm).";
      };
      maxTxPower = mkOption {
        type = types.int;
        default = 20;
        description = "ARM maximum TX power (dBm).";
      };
      clientAware = mkOption {
        type = types.bool;
        default = true;
        description = "ARM client-aware mode (avoid weak-client channels).";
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
        sid=$(printf '%s' "$resp" | sed -n 's/.*<sid>\([^<]*\)<\/sid>.*/\1/p' | head -n 1)
        [ -n "$sid" ] || fail "AP login failed for user ${cfg.adminUser} (sops key ${cfg.adminPasswordSopsKey} does not match the AP?)"
        logout() {
          curl -sk -m 10 -X POST --data-urlencode "opcode=logout" \
            --data-urlencode "sid=$sid" --data-urlencode "ip=127.0.0.1" \
            "$AP/swarm.cgi" >/dev/null 2>&1 || true
        }
        trap 'logout; rm -rf "$RUN"/* 2>/dev/null || true' EXIT

        resp=$(curl -sk -m 60 -X POST \
          --data-urlencode "opcode=config" \
          --data-urlencode "sid=$sid" \
          --data-urlencode "ip=127.0.0.1" \
          --data-urlencode "refresh=false" \
          --data-urlencode "nocache=1" \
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
          --data-urlencode "nocache=1" \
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
