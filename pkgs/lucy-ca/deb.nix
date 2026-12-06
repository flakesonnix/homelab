{
  lib,
  stdenv,
  dpkg,
}:
let
  pname = "lucy-ca";
  version = "2026.10.18";
in
stdenv.mkDerivation {
  inherit pname version;
  nativeBuildInputs = [ dpkg ];
  dontUnpack = true;

  installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        root=$(mktemp -d)
        mkdir -p "$root/DEBIAN" "$root/usr/local/share/ca-certificates"
        install -Dm444 ${./root.crt} "$root/usr/local/share/ca-certificates/lucy-ca.crt"
        cat > "$root/DEBIAN/control" <<EOF
    Package: ${pname}
    Version: ${version}
    Section: misc
    Priority: optional
    Architecture: all
    Maintainer: Lucy <lucy@example.com>
    Description: Lucy homelab CA root certificate
     Installs the public root CA so home.arpa TLS is trusted by clients.
    EOF
        cat > "$root/DEBIAN/postinst" <<'EOF'
    #!/bin/sh
    set -e
    if [ -x /usr/sbin/update-ca-certificates ]; then
      update-ca-certificates
    fi
    EOF
        cat > "$root/DEBIAN/prerm" <<'EOF'
    #!/bin/sh
    set -e
    exit 0
    EOF
        cat > "$root/DEBIAN/postrm" <<'EOF'
    #!/bin/sh
    set -e
    if [ -x /usr/sbin/update-ca-certificates ]; then
      update-ca-certificates --fresh >/dev/null 2>&1 || true
    fi
    EOF
        chmod 0755 "$root/DEBIAN/postinst" "$root/DEBIAN/prerm" "$root/DEBIAN/postrm"
        dpkg-deb --build --root-owner-group "$root" "$out/lucy-ca_${version}_all.deb"
        rm -rf "$root"
        runHook postInstall
  '';

  meta = {
    description = "Debian/Ubuntu package for Lucy's homelab CA root certificate";
    platforms = lib.platforms.all;
  };
}
