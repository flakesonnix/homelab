{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval forceB sopsStub;

  # ---- mopidy module unit tests (eval-time, no audio hardware) ----
  mopidyEnabled = nixosEval [
    sopsStub
    ../../modules/nixos/mopidy.nix
    {
      lucy.services.mopidy.enable = true;
      sops.placeholder."mopidy/jellyfin-password" = "/run/secrets/mopidy/jellyfin-password";
    }
  ];
  mopidyDisabled = nixosEval [
    sopsStub
    ../../modules/nixos/mopidy.nix
  ];
  checkMopidy =
    forceB (mopidyDisabled.lucy.services.mopidy.enable == false) "mopidy: must be disabled by default"
    && forceB (mopidyEnabled.services.mopidy.enable == true) "mopidy: service enabled"
    && forceB (builtins.elem pkgs.mopidy-mpd mopidyEnabled.services.mopidy.extensionPackages) "mopidy: MPD protocol for M.A.L.P./mpc"
    && forceB (builtins.elem pkgs.mopidy-local mopidyEnabled.services.mopidy.extensionPackages) "mopidy: local files backend"
    && forceB (builtins.elem pkgs.mopidy-jellyfin mopidyEnabled.services.mopidy.extensionPackages) "mopidy: jellyfin backend"
    && forceB (builtins.elem pkgs.mopidy-iris mopidyEnabled.services.mopidy.extensionPackages) "mopidy: iris web client"
    && forceB (
      mopidyEnabled.services.mopidy.settings.mpd.hostname == "10.8.0.1"
    ) "mopidy: MPD on LAN, not 0.0.0.0"
    && forceB (
      mopidyEnabled.services.mopidy.settings.http.hostname == "127.0.0.1"
    ) "mopidy: HTTP loopback only (Caddy in front)"
    && forceB (lib.hasInfix "alsasink" mopidyEnabled.services.mopidy.settings.audio.output) "mopidy: direct ALSA output (no PipeWire)"
    && forceB (lib.hasInfix "hw:CARD=CODEC" mopidyEnabled.services.mopidy.settings.audio.output) "mopidy: stable ALSA device (no hw:N,M)"
    && forceB (
      mopidyEnabled.services.mopidy.settings.local.media_dir == "/data/Jellyfin/Music"
    ) "mopidy: music on /data"
    && forceB (
      mopidyEnabled.services.mopidy.settings.jellyfin.hostname == "10.8.0.1:8096"
    ) "mopidy: jellyfin on the mireo host (no microVM)"
    && forceB (mopidyEnabled.lucy.services.mopidy.mpdPort == 6600) "mopidy: mpdPort default"
    && forceB (
      mopidyEnabled.services.mopidy.settings.mpd.port == 6600
    ) "mopidy: mpd.port follows mpdPort"
    && forceB (builtins.elem 6600 mopidyEnabled.networking.firewall.allowedTCPPorts) "mopidy: firewall opens mpdPort"
    && forceB (builtins.elem "audio" mopidyEnabled.users.users.mopidy.extraGroups) "mopidy: audio group for USB interface"
    && forceB (lib.hasInfix "snd-usb-audio" (builtins.toString mopidyEnabled.boot.kernelModules)) "mopidy: USB audio module loaded"
    && forceB (
      !(mopidyEnabled.networking.firewall.interfaces ? wg0)
    ) "mopidy: no retired transit firewall"
    && forceB (!(mopidyDisabled.systemd.services ? mopidy)) "mopidy: no service when disabled";
in
{
  inherit mopidyEnabled mopidyDisabled checkMopidy;
}
