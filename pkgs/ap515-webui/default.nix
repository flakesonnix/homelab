{
  lib,
  stdenv,
  fetchFromGitHub,
  go,
}:

# Standalone source: https://github.com/flakesonnix/ap515-webui
# (Go stdlib-only, no module dependencies -> plain stdenv+go build,
# no buildGoModule/vendorHash needed). Bump rev+hash together;
# the release tag drives the version ldflag below.
stdenv.mkDerivation (finalAttrs: {
  pname = "ap515-webui";
  version = "0.1.0";

  src = fetchFromGitHub {
    owner = "flakesonnix";
    repo = "ap515-webui";
    rev = "v${finalAttrs.version}";
    hash = "sha256-GG9J6uKIiDPD1TmGKBiEXlP1SwOBd2O9Hi2O4nriuA8=";
  };

  nativeBuildInputs = [ go ];

  doCheck = true;
  checkPhase = ''
    export HOME="$TMPDIR"
    export GOCACHE="$TMPDIR/gocache" GOPATH="$TMPDIR/gopath"
    export CGO_ENABLED=0
    go vet ./...
    go test ./...
  '';

  buildPhase = ''
    export HOME="$TMPDIR"
    export GOCACHE="$TMPDIR/gocache" GOPATH="$TMPDIR/gopath"
    export CGO_ENABLED=0
    go build -trimpath -ldflags "-s -w -X github.com/flakesonnix/ap515-webui/internal/server.Version=${finalAttrs.version}" -o ap515-webui ./cmd/ap515-webui
  '';

  installPhase = ''
    install -Dm755 ap515-webui "$out/bin/ap515-webui"
  '';

  meta = {
    description = "Custom WebUI for the Aruba AP515 (Instant) access point";
    homepage = "https://github.com/flakesonnix/ap515-webui";
    license = lib.licenses.mit;
    mainProgram = "ap515-webui";
  };
})
