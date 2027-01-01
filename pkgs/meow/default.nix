{
  lib,
  stdenvNoCC,
  python3,
  makeWrapper,
}:
stdenvNoCC.mkDerivation {
  pname = "meow";
  version = "0.3.0";

  src = ./.;

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/meow" "$out/bin"
    cp meow.py "$out/share/meow/"
    chmod +x "$out/share/meow/meow.py"
    makeWrapper ${lib.getExe python3} "$out/bin/meow" \
      --add-flags "$out/share/meow/meow.py"
    runHook postInstall
  '';

  meta = {
    description = "Homelab launcher + status CLI (delegates to flake apps, probes p53/mireo/nyagate/VMs)";
    mainProgram = "meow";
  };
}
