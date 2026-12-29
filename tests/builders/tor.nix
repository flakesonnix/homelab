{
  pkgs,
  lib,
  self,
  ...
}:
let
  inherit (import ./_common.nix { inherit pkgs lib; }) nixosEval;

  # ---- tor-relay module unit tests (eval-time, no relay traffic) ----
  torRelayEnabled = nixosEval [
    ../../modules/nixos/tor-relay.nix
    {
      lucy.services.torRelay = {
        enable = true;
        contactInfo = "mireo tor relay via gelbetasse.org";
      };
    }
  ];
  torRelayDisabled = nixosEval [
    ../../modules/nixos/tor-relay.nix
  ];
  torRelayNoDir = nixosEval [
    ../../modules/nixos/tor-relay.nix
    {
      lucy.services.torRelay = {
        enable = true;
        dirPort = null;
        forwardHost = null;
      };
    }
  ];
in
{
  inherit
    torRelayEnabled
    torRelayDisabled
    torRelayNoDir
    ;
}
