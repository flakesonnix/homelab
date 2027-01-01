{
  lib,
  stdenv,
  fetchurl,
  esbuild,
  gnutar,
  gzip,
}:

# JsSIP (versatic/JsSIP) browser bundle for the phone WebUI's WebSIP
# softphone. nixpkgs ships no jssip package, and the npm tarball only
# contains the CommonJS sources in lib/ (no prebuilt dist), so bundle
# them here with esbuild (same layout the upstream webpack build
# produces: one IIFE exposing the `JsSIP` global). Runtime deps of
# JsSIP 3.13.5 pinned alongside: debug (+ms), events, sdp-transform.
stdenv.mkDerivation rec {
  pname = "jssip";
  version = "3.13.5";

  jssipSrc = fetchurl {
    url = "https://registry.npmjs.org/jssip/-/jssip-${version}.tgz";
    hash = "sha256-1WHtxcr7O1vpAbtDpPzHM2O2Po/gWI0TheP1lCrxgMw=";
  };
  debugSrc = fetchurl {
    url = "https://registry.npmjs.org/debug/-/debug-4.4.3.tgz";
    hash = "sha256-icGsnJRu6JBah1g3EUUo6X7q414DvjGQWEsiFq9D5Kc=";
  };
  eventsSrc = fetchurl {
    url = "https://registry.npmjs.org/events/-/events-3.3.0.tgz";
    hash = "sha256-LDDdYwtYKZvfqshoj3Y8bzEtKXecUAseNwGh1Ps7U0s=";
  };
  sdpTransformSrc = fetchurl {
    url = "https://registry.npmjs.org/sdp-transform/-/sdp-transform-2.15.0.tgz";
    hash = "sha256-sQFdwd+Nmm6vkZlHEG890gSZU7reK23wKDzmwCCQz+8=";
  };
  msSrc = fetchurl {
    url = "https://registry.npmjs.org/ms/-/ms-2.1.3.tgz";
    hash = "sha256-9mFuFeUw7VUvnaotPOcZY5R8a8fJjJtk/T5nP9AmIsY=";
  };

  dontUnpack = true;
  nativeBuildInputs = [
    esbuild
    gnutar
    gzip
  ];

  buildPhase = ''
    runHook preBuild
    mkdir -p node_modules/jssip node_modules/debug node_modules/events \
      node_modules/sdp-transform node_modules/ms
    tar xzf ${jssipSrc} -C node_modules/jssip --strip-components=1
    tar xzf ${debugSrc} -C node_modules/debug --strip-components=1
    tar xzf ${eventsSrc} -C node_modules/events --strip-components=1
    tar xzf ${sdpTransformSrc} -C node_modules/sdp-transform --strip-components=1
    tar xzf ${msSrc} -C node_modules/ms --strip-components=1
    printf 'module.exports = require("./node_modules/jssip/lib/JsSIP.js");\n' > entry.js
    esbuild entry.js --bundle --format=iife --global-name=JsSIP \
      --platform=browser --minify --outfile=jssip.min.js
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 jssip.min.js $out/share/jssip/jssip.min.js
    install -Dm644 node_modules/jssip/LICENSE.md $out/share/jssip/LICENSE
    runHook postInstall
  '';

  meta = {
    description = "JsSIP browser bundle (SIP over WebSocket/WebRTC) for the phone WebUI";
    homepage = "https://jssip.net";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
