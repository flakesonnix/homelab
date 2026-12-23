{
  lib,
  stdenv,
  fetchurl,
  patchelf,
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
  # The binary self-verifies its SHA256; stripping in fixup would
  # change its bytes and trip the check (9052e946... != b161170b...).
  dontStrip = true;

  nativeBuildInputs = [ patchelf ];

  # Fixup also rewrites DT_RPATH to DT_RUNPATH (one byte, still trips
  # the checksum: f46b2c49...). Restore the shipped tag after fixup.
  postFixup = ''
    patchelf --set-rpath ./lib/lin64 --force-rpath "$out/lib/iventoy"
  '';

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
