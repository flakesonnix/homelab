{
  lib,
  stdenvNoCC,
  python3,
  makeWrapper,
}:
stdenvNoCC.mkDerivation {
  pname = "opencode-webui";
  version = "0.1.0";

  src = ./.;

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/opencode-webui" "$out/bin"
    cp opencode_webui.py index.html "$out/share/opencode-webui/"
    chmod +x "$out/share/opencode-webui/opencode_webui.py"
    makeWrapper ${lib.getExe python3} "$out/bin/opencode-webui" \
      --add-flags "$out/share/opencode-webui/opencode_webui.py"
    runHook postInstall
  '';

  meta = {
    description = "WebUI for local OpenCode sessions (view sessions, continue prompting from other homelab devices)";
    mainProgram = "opencode-webui";
  };
}
