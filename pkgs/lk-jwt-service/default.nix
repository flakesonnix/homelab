{ pkgs }:
let
  version = "0.10.0";
  src = pkgs.fetchFromGitHub {
    owner = "element-hq";
    repo = "lk-jwt-service";
    tag = "v${version}";
    hash = "sha256-wZCIWkq1dwoj0Se86jHw0EIGAFUkiOZ+Dc94oTr+6a0=";
  };
in
pkgs.lk-jwt-service.overrideAttrs (_old: {
  inherit version src;
  cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
    pname = "lk-jwt-service";
    inherit version src;
    hash = "sha256-lUsjLpTYZvPJc3UIxKwiMOiJZb2+w8Ju00gn7wxcVGY=";
  };
})
