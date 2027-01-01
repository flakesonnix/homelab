{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB sopsStub;

  # ---- voip module unit tests (eval-time, no secrets, no network) ----
  # NOTE: voip.nix integrates with asterisk.nix (localTest assertion +
  # extraExtensions hook), but asterisk.nix needs the sops-nix module for
  # standalone eval. The stub below provides the touched options; the real
  # co-import is covered by the p53 host eval (flake check).
  asteriskStub = { lib, ... }: {
    options.services.asteriskLocal = {
      enable = lib.mkEnableOption "stub";
      extraExtensions = lib.mkOption {
        type = lib.types.lines;
        default = "";
      };
      transport.protocol = lib.mkOption {
        type = lib.types.enum [
          "udp"
          "tcp"
          "tls"
        ];
        default = "udp";
      };
    };
  };
  voipEnabled = nixosEval [
    asteriskStub
    ../../modules/nixos/voip.nix
    {
      services.voip.enable = true;
      services.voip.clients.easybell-main = {
        username = "K00000000";
        passwordFile = "/run/secrets/voip/easybell-main";
        did = "004930000000";
        contactUser = "493012345000";
        inboundExtension = "999";
      };
      services.voip.clients.easybell-test = {
        username = "K00000001";
        passwordFile = "/run/secrets/voip/easybell-test";
        did = "004930000001";
        inboundExtension = "999";
      };
      services.voip.clients.eventphone-test = {
        provider = "eventphone";
        username = "4309";
        passwordFile = "/run/secrets/voip/eventphone-test";
        did = "4309";
        inboundExtension = "999";
      };
      services.voip.clients.eventphone-fax-test = {
        provider = "eventphone";
        username = "4310";
        passwordFile = "/run/secrets/voip/eventphone-fax-test";
        did = "4310";
        inboundExtension = null;
        faxDids = [ "4310" ];
      };
    }
  ];
  voipDisabled = nixosEval [ ../../modules/nixos/voip.nix ];
  voipLocal = nixosEval [
    asteriskStub
    ../../modules/nixos/voip.nix
    {
      services.asteriskLocal.enable = true;
      services.voip.enable = true;
      services.voip.localTest.enable = true;
      services.voip.clients.testcall = {
        username = "4309";
        passwordFile = "/run/secrets/voip/testcall";
        did = "4309";
        inboundExtension = "999";
        localPatterns = [ "_[2-7]XXX" ];
      };
    }
  ];
  checkVoip =
    forceB (voipDisabled.services.voip.enable == false) "voip: must be disabled by default"
    && forceB (
      voipEnabled.services.voip.providers.easybell.registrar == "voip.easybell.de"
    ) "voip: easybell registrar default"
    && forceB (
      voipEnabled.services.voip.providers.eventphone.registrar == "hg.eventphone.de"
    ) "voip: eventphone registrar (EPVPN, wiki-verified)"
    && forceB (
      voipEnabled.systemd.services.voip-check.serviceConfig.Type == "oneshot"
    ) "voip: check service is oneshot"
    && forceB (lib.hasInfix "easybell-main" voipEnabled.systemd.services.voip-check.script) "voip: check script covers the client"
    && forceB (
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text != ""
    ) "voip: client descriptor rendered"
    && forceB (lib.hasInfix "voip.easybell.de"
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text
    ) "voip: descriptor carries the registrar"
    && forceB (lib.hasInfix "contact_user=493012345000"
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text
    ) "voip: descriptor carries explicit contactUser"
    && forceB (lib.hasInfix "contact_user=004930000001"
      voipEnabled.environment.etc."voip/clients/easybell-test.conf".text
    ) "voip: contactUser falls back to did"
    && forceB (lib.hasInfix "server_uri=sip:voip.easybell.de" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer carries the registrar"
    && forceB (lib.hasInfix "transport=transport-udp" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer maps to the asteriskLocal transport object"
    && forceB (lib.hasInfix "contact_user=493012345000" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer carries contact_user"
    && forceB (lib.hasInfix "qualify_frequency=60" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer keeps NAT open via qualify"
    && forceB (lib.hasInfix "registrar=hg.eventphone.de"
      voipEnabled.environment.etc."voip/clients/eventphone-test.conf".text
    ) "voip: second provider renders its own registrar"
    && forceB (lib.hasInfix "server_uri=sip:hg.eventphone.de" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer registers at eventphone"
    && forceB (lib.hasInfix "exten => 4310,1,Goto(fax-in,s,1)" voipEnabled.systemd.services.voip-render-trunks.script) "voip: faxDids route to fax-in"
    && forceB (lib.hasInfix "fax_dids=4310"
      voipEnabled.environment.etc."voip/clients/eventphone-fax-test.conf".text
    ) "voip: descriptor carries faxDids"
    && forceB (lib.hasInfix "[easybell-main_in]" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer emits the inbound endpoint"
    && forceB (lib.hasInfix "Dial(PJSIP/999,30)" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer routes inbound to inboundExtension"
    && forceB (lib.hasInfix "enable=yes"
      voipEnabled.services.asterisk.confFiles."dnsmgr.conf"
    ) "voip: dnsmgr enabled for SRV registrar"
    && forceB (lib.hasInfix "999" voipLocal.services.asteriskLocal.extraExtensions) "voip: localTest appends extension 999 via asteriskLocal"
    && forceB (lib.hasInfix "Dial(PJSIP/testcall/sip:\${EXTEN}@voip.easybell.de)" voipLocal.services.asteriskLocal.extraExtensions) "voip: localPatterns route out via trunk";

  # ---- asterisk fax unit tests (eval-time, no calls) ----
  # NOTE: asterisk.nix touches sops options (guarded, but this nixpkgs
  # checks option paths structurally) — same stub pattern as asteriskStub.
  faxEnabled = nixosEval [
    sopsStub
    ../../modules/nixos/asterisk.nix
    {
      services.asteriskLocal.enable = true;
      services.asteriskLocal.fax = {
        enable = true;
        inboxDir = "/tmp/fax-inbox-test";
      };
      services.asteriskLocal.faxSend = {
        enable = true;
        outboxDir = "/tmp/fax-outbox-test";
        queuedDir = "/tmp/fax-queued-test";
      };
    }
  ];
  faxVanilla = nixosEval [
    sopsStub
    ../../modules/nixos/asterisk.nix
    { services.asteriskLocal.enable = true; }
  ];
  checkAsteriskFax =
    forceB (
      faxEnabled.services.asterisk.confFiles ? "udptl.conf"
    ) "fax: udptl.conf rendered when enabled"
    && forceB (lib.hasInfix "udptlstart=4000"
      faxEnabled.services.asterisk.confFiles."udptl.conf"
    ) "fax: UDPTL range present"
    && forceB (
      !(faxVanilla.services.asterisk.confFiles ? "udptl.conf")
    ) "fax: no udptl.conf when disabled"
    && forceB (
      faxEnabled.services.asterisk.package.outPath != faxVanilla.services.asterisk.package.outPath
    ) "fax: spandsp package override active"
    && forceB (lib.any (
      r: lib.hasInfix "/tmp/fax-inbox-test" r
    ) faxEnabled.systemd.tmpfiles.rules) "fax: inbox dir rule present"
    && forceB (
      faxEnabled.systemd.services.fax-poller.serviceConfig.Type == "oneshot"
    ) "fax: poller is oneshot"
    && forceB (
      faxEnabled.systemd.timers.fax-poller.timerConfig.OnUnitActiveSec == "2min"
    ) "fax: poller runs every 2min"
    && forceB (lib.hasInfix "preload => res_fax_spandsp.so"
      faxEnabled.services.asterisk.confFiles."asterisk.conf"
    ) "fax: spandsp modules preloaded (autoload=no)"
    && forceB (
      !lib.hasInfix "res_fax_spandsp" faxVanilla.services.asterisk.confFiles."asterisk.conf"
    ) "fax: no fax preloads when disabled";

  # ---- asterisk WebRTC/WebSIP unit tests (eval-time, no calls) ----
  webRtcEnabled = nixosEval [
    sopsStub
    ../../modules/nixos/asterisk.nix
    {
      services.asteriskLocal.enable = true;
      services.asteriskLocal.phones = {
        browser = {
          extension = "1009";
          password = "browserpw";
          webRtc = true;
        };
        desk = {
          extension = "1003";
          password = "deskpwx";
        };
      };
    }
  ];
  checkWebRtc =
    forceB (
      webRtcEnabled.services.asterisk.confFiles ? "http.conf"
    ) "webrtc: http.conf rendered when a phone is webRtc"
    && forceB (lib.hasInfix "bindport = 8088"
      webRtcEnabled.services.asterisk.confFiles."http.conf"
    ) "webrtc: http server on loopback 8088"
    && forceB (lib.hasInfix "[transport-websocket]"
      webRtcEnabled.services.asterisk.confFiles."pjsip.conf"
    ) "webrtc: websocket transport stanza rendered"
    && forceB (lib.hasInfix "bind = 127.0.0.1:8088"
      webRtcEnabled.services.asterisk.confFiles."pjsip.conf"
    ) "webrtc: websocket transport binds loopback"
    && forceB (lib.hasInfix "webrtc = yes"
      webRtcEnabled.services.asterisk.confFiles."pjsip.conf"
    ) "webrtc: enabled on the webRtc phone endpoint"
    && forceB (lib.hasInfix "allow = ulaw,alaw,g722,opus"
      webRtcEnabled.services.asterisk.confFiles."pjsip.conf"
    ) "webrtc: opus allowed on the webRtc endpoint"
    && forceB (lib.hasInfix "preload => res_pjsip_transport_websocket.so"
      webRtcEnabled.services.asterisk.confFiles."asterisk.conf"
    ) "webrtc: websocket modules preloaded (autoload=no)"
    && forceB (
      !(faxVanilla.services.asterisk.confFiles ? "http.conf")
    ) "webrtc: no http.conf without a webRtc phone";
in
{
  inherit
    asteriskStub
    voipEnabled
    voipDisabled
    voipLocal
    checkVoip
    sopsStub
    faxEnabled
    faxVanilla
    checkAsteriskFax
    webRtcEnabled
    checkWebRtc
    ;
}
