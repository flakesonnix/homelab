{
  lib,
  stdenv,
  fetchurl,
}:

# NOTE: keep the shipped ELF byte-identical. iVentoy verifies its own
# binary checksum at startup ("Linux x86_64 checksum not match") and
# refuses to run any patched copy, so there is deliberately no
# autoPatchelf here. The NixOS module runs it through the nix-ld
# loader drop-in instead (see modules/nixos/iventoy.nix).
stdenv.mkDerivation (finalAttrs: {
  pname = "iventoy";
  version = "1.0.52";

  src = fetchurl {
    url = "https://github.com/ventoy/PXE/releases/download/v${finalAttrs.version}/iventoy-${finalAttrs.version}-linux-x86_64-free.tar.gz";
    hash = "sha256-hxwyxRx72IXNQ7c/NkmoeNFD2Tdm9efeuy8jfDYJwDs=";
  };

  sourceRoot = "iventoy";
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -a . "$out"/
    runHook postInstall
  '';

  meta = {
    description = "iVentoy PXE boot server (Free edition, x86_64 Linux)";
    homepage = "https://www.iventoy.com/en/";
    license = lib.licenses.unfree;
    mainProgram = "iventoy";
    platforms = [ "x86_64-linux" ];
  };
})
