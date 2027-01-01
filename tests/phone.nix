{
  pkgs,
  lib,
  self,
}:
let
  mireo = self.nixosConfigurations.mireo.config;
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;

  # phone-webui soft-depends on asteriskLocal (asterisk user, CLI
  # socket, fax spools) — stub the touched options like voip.nix does.
  asteriskStub =
    { lib, ... }:
    {
      options.services.asteriskLocal = {
        enable = lib.mkEnableOption "stub";
        phones = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                extension = lib.mkOption { type = lib.types.str; };
                webRtc = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
              };
            }
          );
          default = { };
        };
        fax.inboxDir = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        faxSend.outboxDir = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        faxSend.queuedDir = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
      };
    };

  enabled = nixosEval [
    asteriskStub
    ../modules/nixos/phone-webui.nix
    {
      services.asteriskLocal = {
        enable = true;
        phones.lucy = {
          extension = "1001";
          webRtc = true;
        };
        fax.inboxDir = "/tmp/phone-fax/inbox";
        faxSend = {
          outboxDir = "/tmp/phone-fax/outbox";
          queuedDir = "/tmp/phone-fax/queued";
        };
      };
      services.phoneWebui.enable = true;
      # phone-webui interpolates the asterisk CLI path from the real
      # nixpkgs option (already declared by the default module set).
      services.asterisk.package = pkgs.hello;
    }
  ];
  disabled = nixosEval [ ../modules/nixos/phone-webui.nix ];
  unit = enabled.systemd.services.phone-webui;
  caddyVhost = mireo.services.caddy.virtualHosts."https://phone.home.arpa".extraConfig or "";
  dnsHosts = mireo.microvm.vms.dns.config.config.networking.hosts."10.8.0.1" or [ ];
  pjsipConf = mireo.sops.templates."asterisk-pjsip.conf".content or "";
  asteriskConf = mireo.services.asterisk.confFiles."asterisk.conf" or "";

  fakeAsterisk = pkgs.writeText "fake-asterisk" ''
    #!/bin/sh
    case "$*" in
      *"core show version"*) echo "Asterisk 22.12.0 stub" ;;
      *"pjsip show endpoints"*) printf 'Endpoint:  lucy                                          Not in use    0 of inf\n    Contact:  lucy/sip:lucy@10.8.0.176:5060  abc Expires:     297\n' ;;
      *"pjsip show registrations"*) printf 'Registration: eventphone/sip:hg.eventphone.de\n  Status: Registered            Expires: 1675\n' ;;
      *"core show channels"*) printf 'Channel              Location             State\nPJSIP/lucy-00000001  1001@from-internal   Up      Dial()\n' ;;
    esac
  '';
  jssipJs = "${pkgs.callPackage ../pkgs/jssip { }}/share/jssip/jssip.min.js";
in
# phone-webui must stay loopback-only behind Caddy+ldap-guard, run as
# the asterisk user (CLI + fax spool), follow the asteriskLocal fax
# dirs, and mireo must run the whole stack (Asterisk + voip + WebRTC
# transport + fax preloads) with the /ws proxy to Asterisk.
assert lib.assertMsg (
  !disabled.services.phoneWebui.enable && !(disabled.systemd.services ? phone-webui)
) "phone-webui: must be disabled by default with no unit";
assert lib.assertMsg (
  unit.serviceConfig.User == "asterisk"
  && lib.hasInfix "phone.py" unit.serviceConfig.ExecStart
  && lib.hasInfix "--listen 127.0.0.1" unit.serviceConfig.ExecStart
  && lib.hasInfix "--port 8912" unit.serviceConfig.ExecStart
  && lib.hasInfix "--fax-outbox /tmp/phone-fax/outbox" unit.serviceConfig.ExecStart
  && lib.hasInfix "jssip.min.js" unit.serviceConfig.ExecStart
) "phone-webui: enabled unit runs phone.py as asterisk on loopback with stub fax dirs";
assert lib.assertMsg (
  mireo.services.phoneWebui.enable
  && mireo.services.phoneWebui.listen == "127.0.0.1"
  && mireo.services.phoneWebui.port == 8912
  && mireo.services.asteriskLocal.enable
  && mireo.services.voip.enable
  && mireo.services.asteriskLocal.phones.lucy.webRtc
  && mireo.services.asteriskLocal.fax.inboxDir == "/var/lib/asterisk/fax/inbox"
  && mireo.services.asteriskLocal.faxSend.outboxDir == "/var/lib/asterisk/fax/outbox"
) "phone: mireo runs asteriskLocal + voip + phoneWebui, lucy is WebRTC, fax spools on rootfs";
assert lib.assertMsg (
  # Parent rule required: without it tmpfiles creates /var/lib/asterisk/fax
  # as root, refuses the children ("unsafe path transition") and the fax
  # spools never exist -> phone-webui dies at namespace setup (2027-01-01).
  lib.elem "d /var/lib/asterisk/fax 0755 asterisk asterisk - -" mireo.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/inbox 0755 asterisk asterisk - -" mireo.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/outbox 0755 asterisk asterisk - -" mireo.systemd.tmpfiles.rules
  && lib.elem "d /var/lib/asterisk/fax/queued 0755 asterisk asterisk - -" mireo.systemd.tmpfiles.rules
) "phone: tmpfiles must create the fax parent dir asterisk-owned before the spool subdirs";
assert lib.assertMsg (
  lib.hasInfix "[transport-websocket]" pjsipConf
  && lib.hasInfix "bind = 127.0.0.1:8088" pjsipConf
  && lib.hasInfix "webrtc = yes" pjsipConf
  && (mireo.services.asterisk.confFiles ? "http.conf")
  && lib.hasInfix "bindport = 8088" mireo.services.asterisk.confFiles."http.conf"
) "phone: WebRTC websocket transport + http.conf rendered for the WebSIP phone";
assert lib.assertMsg (
  lib.hasInfix "preload => res_fax_spandsp.so" asteriskConf
  && lib.hasInfix "preload => res_pjsip_transport_websocket.so" asteriskConf
  && lib.hasInfix "preload => codec_opus_open_source.so" asteriskConf
) "phone: fax + websocket/opus modules preloaded (autoload=no)";
assert lib.assertMsg (
  lib.hasInfix "forward_auth 127.0.0.1:9099" caddyVhost
  && lib.hasInfix "reverse_proxy 127.0.0.1:8912" caddyVhost
  && lib.hasInfix "reverse_proxy 127.0.0.1:8088" caddyVhost
  && lib.hasInfix "@ws" caddyVhost
) "phone: https vhost ldap-guards the WebUI and proxies /ws to Asterisk";
assert lib.assertMsg (
  lib.any (r: lib.hasPrefix "phone." r) mireo.services.dnsmasq.settings.host-record
  && lib.elem "phone.home.arpa" dnsHosts
) "phone: dnsmasq + AdGuard (dns VM) must resolve phone.home.arpa to mireo";
pkgs.runCommand "phone-check"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.curl
    ];
  }
  ''
    python3 ${../scripts/phone.py} --selftest

    cp ${fakeAsterisk} fake-asterisk && chmod +x fake-asterisk
    mkdir -p fax/inbox fax/outbox fax/queued
    printf '%%PDF-1.7 faxfixture\n' > fax/inbox/fax-20261231-120000-6983.pdf
    printf '[{"name":"lucy","extension":"1001","webRtc":true}]' > ext.json
    printf ',1001,999,2026-12-31 12:00:00,5,4,ANSWERED,DOCUMENTATION,1700.1,\n' > cdr.csv

    python3 ${../scripts/phone.py} \
      --listen 127.0.0.1 --port 18912 \
      --asterisk-bin "$PWD/fake-asterisk" \
      --extensions-json "$PWD/ext.json" \
      --jssip-js ${jssipJs} \
      --fax-inbox "$PWD/fax/inbox" --fax-outbox "$PWD/fax/outbox" \
      --fax-queued "$PWD/fax/queued" --cdr-file "$PWD/cdr.csv" &
    pid=$!
    trap 'kill $pid 2>/dev/null || true' EXIT

    for i in $(seq 1 50); do
      curl -fs http://127.0.0.1:18912/healthz >/dev/null && break
      sleep 0.2
    done
    curl -fs http://127.0.0.1:18912/ | grep -q "WebSIP"
    curl -fs http://127.0.0.1:18912/ | grep -q "Nebenstellen"
    curl -fs http://127.0.0.1:18912/api/status | grep -q '"name": "lucy"'
    curl -fs http://127.0.0.1:18912/api/status | grep -q '"status": "Registered"'
    curl -fs http://127.0.0.1:18912/api/extensions | grep -q '"extension": "1001"'
    curl -fs http://127.0.0.1:18912/api/cdr | grep -q '"dst": "999"'
    curl -fs http://127.0.0.1:18912/jssip.min.js -o jssip.downloaded.js
    grep -q "JsSIP" jssip.downloaded.js
    curl -fs http://127.0.0.1:18912/api/fax | grep -q "fax-20261231-120000-6983"

    # Fax upload lands in the outbox under the poller contract name.
    code=$(curl -s -o resp.json -w '%{http_code}' -X POST \
      http://127.0.0.1:18912/api/fax/send -H 'Content-Type: application/json' \
      -d '{"number":"6983","filename":"Test Brief.pdf","b64":"JVBERi0xLjcgZm9v"}')
    test "$code" = 201
    grep -q '6983__Test_Brief.pdf' resp.json
    test -f fax/outbox/6983__Test_Brief.pdf

    # Download works for a real spool file; traversal is refused.
    curl -fs 'http://127.0.0.1:18912/api/fax/download?dir=inbox&file=fax-20261231-120000-6983.pdf' | grep -q "%PDF-"
    code=$(curl -s -o /dev/null -w '%{http_code}' \
      'http://127.0.0.1:18912/api/fax/download?dir=inbox&file=..%2f..%2fetc%2fpasswd')
    test "$code" = 404

    kill $pid
    trap - EXIT
    touch "$out"
  ''
