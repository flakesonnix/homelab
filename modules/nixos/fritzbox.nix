# Declarative management of the FRITZ!Box (6660 Cable, FritzOS 8.02).
#
# The desired state is declared as typed `lucy.services.fritzbox.*`
# options in Nix (concrete homelab values: data/hosts/mireo/settings.nix).
# mireo fetches the box's live configuration export over TR-064
# (DeviceConfig X_AVM-DE_GetConfigFile), verifies its AVM checksum,
# patches the declared settings in the exported ar7.cfg text, recomputes
# the checksum, and re-imports the result (X_AVM-DE_SetConfigFile) --
# but only when the live state drifts from the declaration. Settings
# that are not declared here are preserved as-is from the live config
# (the fetch happens at apply time, so the result always matches the
# running firmware's export schema). New settings are added the same
# way the IPv6 delegation stanza below was: a typed option plus one
# anchored, exactly-one-match replacement in the embedded perl fixer.
#
# Why export/patch/import and not TR-064 setters or the web UI? The
# IPv6 prefix-delegation length (`dpcpv6_default_pdlen` /
# `dhcpv6c_wanted_prefixlen`) is exposed by neither: TR-064 has no
# such setter (checked against the live box's SCPDs, FritzOS 8.02) and
# the UI caps the requested length at /62. Vodafone Kabel delegates a
# /56; with the stock /62 the box cannot carve out a downstream /64
# for mireo (verified live 2026-12-25, see data/hosts/mireo/
# settings.nix). The manual fix back then was exactly this flow by
# hand (export -> edit 3 lines -> fix checksum -> re-import); this
# module automates it. The checksum algorithm (a semantic CRC32 over
# the canonicalised export, not over the raw file bytes) is a port of
# Streetblock/fritzbox-checksum-fixer (MIT) -- see the embedded perl
# fixer; its output was verified byte-identical to the hand-patched
# 2026-12-25 export.
#
# Secrets never enter the Nix store: both passwords come from sops
# (see the *SopsKey options) via systemd credentials and are only
# held in memory/tmpfs by the apply service. The patched export
# (which contains the box's secrets in AVM-encrypted form) exists
# only on tmpfs under /run/fritzbox and is removed on exit. The box
# downloads it from a one-shot HTTP server on this host -- the
# filename carries a random token and the port is only reachable
# from the WAN segment (firewall rules below).
#
# Prerequisites:
# - sops keys `fritzbox/password` (the TR-064/UI user password; must
#   match the box) and `fritzbox/export-password` (freely chosen
#   transfer password for the config file; the same value is given
#   to GetConfigFile/SetConfigFile) must exist in
#   hosts/mireo/secrets.yaml BEFORE enabling this service, or
#   activation fails. Rollback: set enable = false and redeploy.
# - The TR-064 user must exist on the box (FritzOS login page lists
#   it; default here is the homelab box's user).
#
# Behaviour notes:
# - Importing a config reboots the FRITZ!Box (WAN/LAN outage of a few
#   minutes). That is why the service imports only on drift; the
#   common case (conforming box) is a read-only fetch + compare.
# - Verification of the post-import state happens on the next timer
#   run (the box is unreachable while rebooting).
# - dryRun = true performs the fetch, checksum verification and
#   patching, prints the resulting stanza, and does NOT import.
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
    mkMerge
    optionalString
    ;
  inherit (import ../../lib/types.nix { inherit lib; }) ipv4;

  cfg = config.lucy.services.fritzbox;

  # ------------------------------------------------------------------
  # Embedded perl fixer: AVM export checksum + ipv6 stanza patcher.
  #   verify FILE     exit 0 iff stored END OF EXPORT crc == computed
  #   show FILE       print "default_pdlen=N use_wanted=yes|no wanted=N"
  #   patch FILE LEN  set the top-level ipv6{} PD stanza to LEN (in
  #                   place), recompute + rewrite the END OF EXPORT crc
  # The checksum is the semantic CRC32 from Streetblock's
  # fritzbox-checksum-fixer (MIT): ROOT `key=value` lines feed
  # `key + value + NUL`; CFGFILE/B64FILE/BINFILE headers feed
  # `name + NUL`; CFGFILE content lines feed with a one-line delay
  # (last line of each file without its EOL); B64FILE/BINFILE payloads
  # feed decoded. Lines have `\\` collapsed to `\` first (as upstream).
  # ------------------------------------------------------------------
  exportFixer = pkgs.writeText "fritzbox-export-fix.pl" ''
    #!/usr/bin/env perl
    use strict;
    use warnings;
    use MIME::Base64 qw(decode_base64);

    my @CRC_TAB;
    for my $i (0 .. 255) {
      my $c = $i;
      for (1 .. 8) { $c = ($c & 1) ? (0xEDB88320 ^ ($c >> 1)) : ($c >> 1); }
      $CRC_TAB[$i] = $c;
    }
    sub crc32_update {
      my ($state, $bytes) = @_;
      my $crc = ($state ^ 0xFFFFFFFF) & 0xFFFFFFFF;
      for my $b (unpack("C*", $bytes)) {
        $crc = $CRC_TAB[($crc ^ $b) & 0xFF] ^ ($crc >> 8);
      }
      return ($crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
    }
    sub strip_eol {
      my ($l) = @_;
      $l =~ s/\r\n\z// or $l =~ s/\n\z//;
      return $l;
    }
    sub export_crc {
      my ($text) = @_;
      my $crc = 0;
      my $old;
      my $state = "NONE";
      my $last_cfg_line;
      my @lines = $text =~ /[^\r\n]*(?:\r\n|\n|$)/g;
      pop @lines if @lines && $lines[-1] eq "";
      for my $original_line (@lines) {
        my $line = $original_line;
        $line =~ s/\\\\/\\/g;
        my $no_eol = strip_eol($line);
        if ($state eq "NONE") {
          $state = "ROOT" if $no_eol =~ /^\*+.*CONFIGURATION EXPORT.*/;
          next;
        }
        if ($state eq "ROOT") {
          if ($no_eol =~ /\*+\s+END OF EXPORT\s+([0-9A-Fa-f]{8})\s+\*+/) {
            $old = uc $1;
            last;
          }
          if ($no_eol =~ /^(\w+)\s*=\s*(.*?)\s*$/) {
            $crc = crc32_update($crc, $1 . $2 . "\0");
            next;
          }
          if ($no_eol =~ /^\*+\s+(?:CRYPTED)?BINFILE:\s*([^\s]+)\s*.*$/) {
            $state = "BINFILE";
            $crc = crc32_update($crc, $1 . "\0");
            next;
          }
          if ($no_eol =~ /^\*+\s+(?:CRYPTED)?B64FILE:\s*([^\s]+)\s*.*$/) {
            $state = "B64FILE";
            $crc = crc32_update($crc, $1 . "\0");
            next;
          }
          if ($no_eol =~ /^\*+\s+CFGFILE:\s*([^\s]+)\s*.*$/) {
            $state = "CFGFILE";
            $last_cfg_line = undef;
            $crc = crc32_update($crc, $1 . "\0");
            next;
          }
        }
        elsif ($state eq "BINFILE") {
          if ($no_eol =~ /^\*+\s+END OF FILE\s+\*+.*$/) { $state = "ROOT"; next; }
          my $payload = strip_eol($line);
          $payload =~ s/^\s+//; $payload =~ s/\s+\z//;
          if (length $payload) {
            $payload =~ s/\s+//g;
            $crc = crc32_update($crc, pack("H*", $payload));
          }
          next;
        }
        elsif ($state eq "B64FILE") {
          if ($no_eol =~ /^\*+\s+END OF FILE\s+\*+.*$/) { $state = "ROOT"; next; }
          my $payload = strip_eol($line);
          $payload =~ s/^\s+//; $payload =~ s/\s+\z//;
          if (length $payload) {
            $crc = crc32_update($crc, decode_base64($payload));
          }
          next;
        }
        elsif ($state eq "CFGFILE") {
          if ($no_eol =~ /^\*+\s+END OF FILE\s+\*+.*$/) {
            if (defined $last_cfg_line) {
              $crc = crc32_update($crc, strip_eol($last_cfg_line));
              $last_cfg_line = undef;
            }
            $state = "ROOT";
            next;
          }
          $crc = crc32_update($crc, $last_cfg_line) if defined $last_cfg_line;
          $last_cfg_line = $line;
          next;
        }
      }
      die "END OF EXPORT not found\n" unless defined $old;
      return (sprintf("%08X", $crc), $old);
    }

    my $cmd = shift @ARGV or die "usage: fix.pl verify|show|patch FILE [prefixlen]\n";
    my $file = shift @ARGV or die "no file\n";
    open my $fh, "<", $file or die "$file: $!";
    binmode $fh;
    local $/;
    my $text = <$fh>;
    close $fh;

    # Top-level ipv6{} stanza only. The anchor sequence (dhcpv6lanmode
    # + dpcpv6_default_pdlen + dhcpv6_preference) is unique to it; the
    # multiwan/ipv6_lte block further down lacks all three preceding
    # lines and must stay untouched (verified against the 2026-12-25
    # hand patch).
    my $stanza_re = qr/(dhcpv6lanmode = dhcpv6lanmode_onlyprefixes;\n[ \t]*dpcpv6_default_pdlen = )(\d+)(;\n[ \t]*dhcpv6_preference = 0;\n[ \t]*dhcpv6c_use_wanted_prefixlen = )(yes|no)(;\n[ \t]*dhcpv6c_wanted_prefixlen = )(\d+)(;)/;

    if ($cmd eq "verify") {
      my ($new, $old) = export_crc($text);
      print "stored=$old computed=$new\n";
      exit($old eq $new ? 0 : 1);
    }
    elsif ($cmd eq "show") {
      $text =~ $stanza_re or die "ipv6 stanza not found\n";
      print "default_pdlen=$2 use_wanted=$4 wanted=$6\n";
    }
    elsif ($cmd eq "patch") {
      my $len = shift @ARGV or die "no prefixlen\n";
      my $count = 0;
      $text =~ s/$stanza_re/$count++; $1 . $len . $3 . "yes" . $5 . $len . $7/ge;
      die "stanza matches=$count (expected 1)\n" unless $count == 1;
      my ($new, $old) = export_crc($text);
      $text =~ s/(\*+\s+END OF EXPORT\s+)[0-9A-Fa-f]{8}(\s+\*+)/$1 . $new . $2/e
        or die "END OF EXPORT line not found\n";
      open my $out, ">", $file or die "$file: $!";
      binmode $out;
      print $out $text;
      close $out;
      print "patched prefixlen=$len old_crc=$old new_crc=$new\n";
    }
    else { die "unknown cmd $cmd\n"; }
  '';

  # Desired IPv6 PD length as a shell string ("" = not declared).
  desiredLen = if cfg.ipv6.prefixLength == null then "" else toString cfg.ipv6.prefixLength;

  ipv6 = types.submodule {
    options = {
      prefixLength = mkOption {
        type = types.nullOr types.int;
        default = null;
        description = ''
          Requested DHCPv6 prefix-delegation length on the WAN side
          (e.g. 56 for Vodafone Kabel). Sets the top-level ipv6{}
          stanza atomically: dpcpv6_default_pdlen = N,
          dhcpv6c_use_wanted_prefixlen = yes,
          dhcpv6c_wanted_prefixlen = N. null leaves the stanza
          untouched (check-only run).
        '';
      };
    };
  };
in
{
  options.lucy.services.fritzbox = {
    enable = mkEnableOption "declarative FRITZ!Box management (TR-064 config fetch/patch/import)";
    ipAddress = mkOption {
      type = ipv4;
      default = "192.168.178.1";
      description = "FRITZ!Box management IPv4 (TR-064 on :49000).";
    };
    username = mkOption {
      type = types.str;
      default = "fritz2272";
      description = ''
        TR-064 user account on the box (listed on its login page;
        created when the box was set up).
      '';
    };
    passwordSopsKey = mkOption {
      type = types.str;
      default = "fritzbox/password";
      description = "sops key with the FRITZ!Box user password (must match the box).";
    };
    exportPasswordSopsKey = mkOption {
      type = types.str;
      default = "fritzbox/export-password";
      description = ''
        sops key with the config-transfer password handed to
        X_AVM-DE_GetConfigFile/SetConfigFile (freely chosen; the box
        embeds the matching Password= header in every export).
      '';
    };
    serveAddress = mkOption {
      type = ipv4;
      default = "192.168.178.25";
      description = ''
        This host's WAN-side IPv4 that the box downloads the patched
        export from during import (mireo's FritzBox-LAN address).
      '';
    };
    servePort = mkOption {
      type = types.port;
      default = 18080;
      description = "One-shot HTTP port for the import file (WAN segment only, see firewall rules).";
    };
    ipv6 = mkOption {
      type = ipv6;
      default = { };
      description = "Declared IPv6 delegation settings patched into ar7.cfg.";
    };
    applyInterval = mkOption {
      type = types.str;
      default = "30min";
      description = "Drift-check interval (systemd timer OnUnitActiveSec).";
    };
    dryRun = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Fetch + verify + patch and print the result, but do not
        import (no box reboot). Read-only towards the box except for
        generating the export.
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion =
            cfg.ipv6.prefixLength == null || (cfg.ipv6.prefixLength >= 48 && cfg.ipv6.prefixLength <= 64);
          message = "lucy.services.fritzbox.ipv6.prefixLength must be between 48 and 64 (Vodafone Kabel delegates a /56).";
        }
      ];

      sops.secrets = {
        "${cfg.passwordSopsKey}" = { };
        "${cfg.exportPasswordSopsKey}" = { };
      };

      # The import file is served on the WAN segment only. Both WAN
      # interface names: enp4s0 with the SAS card at 01:00.0, enp3s0
      # without (PCI enumeration, see data/hosts/mireo/settings.nix).
      # The server itself lives for seconds per import and the
      # filename carries an unguessable random token.
      networking.firewall.interfaces."enp3s0".allowedTCPPorts = [ cfg.servePort ];
      networking.firewall.interfaces."enp4s0".allowedTCPPorts = [ cfg.servePort ];

      systemd.services.fritzbox-apply = {
        description = "Apply declarative FRITZ!Box configuration";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          RuntimeDirectory = "fritzbox";
          RuntimeDirectoryMode = "0700";
          LoadCredential = [
            "password:/run/secrets/${cfg.passwordSopsKey}"
            "export-password:/run/secrets/${cfg.exportPasswordSopsKey}"
          ];
          Environment = lib.optional cfg.dryRun "FRITZBOX_DRY_RUN=1";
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
          perl
          python3
        ];
        script = ''
          set -euo pipefail
          BOX="http://${cfg.ipAddress}:49000"
          CRED=/run/credentials/fritzbox-apply.service
          RUN=/run/fritzbox
          install -d -m 0700 "$RUN"
          SERVER_PID=""
          cleanup() {
            if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null || true; fi
            rm -rf "$RUN"/* 2>/dev/null || true
          }
          trap cleanup EXIT

          PW=$(cat "$CRED/password")
          EXPORT_PW=$(cat "$CRED/export-password")
          redact() {
            local out="$1" s
            for s in "$PW" "$EXPORT_PW"; do
              [ -n "$s" ] && out=''${out//"$s"/<redacted>}
            done
            printf '%s' "$out"
          }
          fail() {
            echo "fritzbox-apply: $1" >&2
            if [ -n "''${2:-}" ]; then
              printf '%s\n' "$(redact "$2")" | head -c 2000 >&2
            fi
            exit 1
          }
          xml_escape() {
            printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' \
              -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
          }
          # soap ACTION ARGS_XML OUTFILE -> http code on stdout
          soap() {
            local action="$1" args="$2" out="$3"
            curl -sS -m 60 --digest -u "${cfg.username}:$PW" \
              -H 'Content-Type: text/xml; charset="utf-8"' \
              -H "SOAPACTION: \"urn:dslforum-org:service:DeviceConfig:1#$action\"" \
              -d "<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:$action xmlns:u=\"urn:dslforum-org:service:DeviceConfig:1\">$args</u:$action></s:Body></s:Envelope>" \
              -o "$out" -w '%{http_code}' "$BOX/upnp/control/deviceconfig" 2>&1 \
              | tail -n 1 || echo 000
          }
          soap_guard() {
            # $1=respfile $2=context: die on SOAP fault / HTTP error body
            if grep -q '<s:Fault>' "$1" || grep -q '<faultstring>' "$1"; then
              fail "$2 returned a SOAP fault" "$(cat "$1")"
            fi
          }

          # --- Fetch live export (read-only) ---
          args="<NewX_AVM-DE_Password>$(xml_escape "$EXPORT_PW")</NewX_AVM-DE_Password>"
          code=$(soap X_AVM-DE_GetConfigFile "$args" "$RUN/get_resp.xml")
          [ "$code" = "200" ] || fail "GetConfigFile failed (HTTP $code) -- TR-064 user ${cfg.username} / passwordSopsKey mismatch?" "$(cat "$RUN/get_resp.xml" 2>/dev/null)"
          soap_guard "$RUN/get_resp.xml" "GetConfigFile"
          url=$(sed -n 's/.*<NewX_AVM-DE_ConfigFileUrl>\([^<]*\)<\/NewX_AVM-DE_ConfigFileUrl>.*/\1/p' "$RUN/get_resp.xml" | head -n 1 | sed 's/&amp;/\&/g')
          [ -n "$url" ] || fail "GetConfigFile returned no config URL" "$(cat "$RUN/get_resp.xml")"
          curl -sS -m 60 -o "$RUN/current.export" "$url" \
            || fail "config download failed"
          grep -q 'CONFIGURATION EXPORT' "$RUN/current.export" \
            || fail "downloaded file is not a FRITZ!Box export"

          # Refuse to patch anything we cannot verify (firmware drift).
          perl ${exportFixer} verify "$RUN/current.export" >/dev/null \
            || fail "export checksum mismatch -- refusing to patch (export format drift?); stored CRC in file does not match computed CRC"

          DESIRED="${desiredLen}"
          if [ -z "$DESIRED" ]; then
            echo "fritzbox-apply: no ipv6.prefixLength declared; export verified, nothing to apply"
            exit 0
          fi

          cur=$(perl ${exportFixer} show "$RUN/current.export") \
            || fail "ipv6 stanza not found in export -- refusing to patch (firmware format drift?)"
          cur_default=$(printf '%s' "$cur" | sed -n 's/.*default_pdlen=\([0-9]*\).*/\1/p')
          cur_use=$(printf '%s' "$cur" | sed -n 's/.*use_wanted=\([a-z]*\).*/\1/p')
          cur_wanted=$(printf '%s' "$cur" | sed -n 's/.*wanted=\([0-9]*\).*/\1/p')
          echo "fritzbox-apply: live ipv6 PD stanza: default_pdlen=$cur_default use_wanted_prefixlen=$cur_use wanted_prefixlen=$cur_wanted (desired: $DESIRED/yes/$DESIRED)"

          if [ "$cur_default" = "$DESIRED" ] && [ "$cur_use" = "yes" ] && [ "$cur_wanted" = "$DESIRED" ]; then
            echo "fritzbox-apply: FRITZ!Box configuration conforms to the declaration"
            exit 0
          fi

          # --- Patch a tmpfs copy and re-verify its checksum ---
          token=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
          fname="patched-$token.export"
          cp "$RUN/current.export" "$RUN/$fname"
          perl ${exportFixer} patch "$RUN/$fname" "$DESIRED" \
            || fail "patching the export failed (stanza anchor mismatch?)"
          perl ${exportFixer} verify "$RUN/$fname" >/dev/null \
            || fail "patched export fails checksum verification -- refusing to import"
          patched_stanza=$(perl ${exportFixer} show "$RUN/$fname")
          echo "fritzbox-apply: patched stanza: $patched_stanza"

          if [ "''${FRITZBOX_DRY_RUN:-}" = "1" ]; then
            echo "fritzbox-apply: dry-run, patched export verified in $RUN/$fname -- not importing"
            grep -A2 -B2 'dpcpv6_default_pdlen' "$RUN/$fname" | head -n 20
            exit 0
          fi

          # --- Serve the patched file and hand its URL to the box ---
          python3 -m http.server ${toString cfg.servePort} \
            --bind ${cfg.serveAddress} --directory "$RUN" \
            >"$RUN/http.log" 2>&1 &
          SERVER_PID=$!
          ready=0
          for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
            if curl -s -o /dev/null -m 2 -I "http://${cfg.serveAddress}:${toString cfg.servePort}/" 2>/dev/null; then
              ready=1; break
            fi
            sleep 0.5
          done
          [ "$ready" = "1" ] || fail "one-shot HTTP server did not come up on ${cfg.serveAddress}:${toString cfg.servePort}"

          file_url="http://${cfg.serveAddress}:${toString cfg.servePort}/$fname"
          args="<NewX_AVM-DE_Password>$(xml_escape "$EXPORT_PW")</NewX_AVM-DE_Password><NewX_AVM-DE_ConfigFileUrl>$(xml_escape "$file_url")</NewX_AVM-DE_ConfigFileUrl>"
          # The box downloads the file, imports it and reboots -- the
          # SOAP response may be cut off by the reboot, so the HTTP
          # access log (below) is the success signal, not curl's exit.
          code=$(soap X_AVM-DE_SetConfigFile "$args" "$RUN/set_resp.xml" || true)
          sleep 3
          if grep -q "GET /$fname" "$RUN/http.log"; then
            echo "fritzbox-apply: box fetched the patched configuration (SOAP HTTP $code); import triggered, FRITZ!Box reboots now -- conformity is verified on the next timer run"
            exit 0
          fi
          fail "box did not fetch the patched configuration (SOAP HTTP $code)" "$(cat "$RUN/set_resp.xml" 2>/dev/null)"
        '';
      };

      systemd.timers.fritzbox-apply = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          # OnActiveSec (from timer start), NOT OnBootSec: activation
          # restarts this timer on every switch, and with OnBootSec the
          # boot-relative trigger is long past -> fires instantly during
          # switch-to-configuration -> a failed fetch (box unreachable /
          # sops pw mismatch) fails the whole switch (exit 4) and
          # deploy-rs rolls back. 2min after timer start keeps the
          # boot behaviour and clears the activation window.
          OnActiveSec = "2min";
          OnUnitActiveSec = cfg.applyInterval;
          RandomizedDelaySec = "30s";
          Unit = "fritzbox-apply.service";
        };
      };
    }
  ]);
}
