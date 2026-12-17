{
  lib,
  stdenv,
  rpm,
}:
let
  pname = "lucy-ca";
  version = "2026.10.18";
in
stdenv.mkDerivation {
  inherit pname version;
  nativeBuildInputs = [ rpm ];
  dontUnpack = true;

  installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        top=$(mktemp -d)
        mkdir -p "$top/BUILD" "$top/BUILDROOT" "$top/RPMS" "$top/SRPMS" "$top/SPECS" "$top/SOURCES" "$top/tmp" "$top/rpmdb"
        chmod -R 0777 "$top"
        install -Dm444 ${./root.crt} "$top/SOURCES/lucy-ca.crt"
        cat > "$top/SPECS/lucy-ca.spec" <<'EOF'
    Name:           lucy-ca
    Version:        ${version}
    Release:        1
    Summary:        Lucy homelab CA root certificate
    License:        MIT
    BuildArch:      noarch
    URL:            https://github.com/lucy/dotfiles

    Source0:        lucy-ca.crt

    %description
    Public root CA for Lucy's homelab. Trusts TLS certificates for home.arpa
    and all its subdomains.

    %build

    %install
    mkdir -p %{buildroot}/etc/pki/ca-trust/source/anchors
    install -m 0644 %{SOURCE0} %{buildroot}/etc/pki/ca-trust/source/anchors/lucy-ca.crt

    %files
    /etc/pki/ca-trust/source/anchors/lucy-ca.crt

    %post
    if [ -x /usr/bin/update-ca-trust ]; then
      /usr/bin/update-ca-trust extract >/dev/null 2>&1 || :
    fi

    %postun
    if [ "$1" -eq 0 ] && [ -x /usr/bin/update-ca-trust ]; then
      /usr/bin/update-ca-trust extract >/dev/null 2>&1 || :
    fi
    EOF
        rpmbuild \
          --define "_topdir $top" \
          --define "_dbpath $top/rpmdb" \
          --define "_tmppath $top/tmp" \
          --define "_builddir $top/BUILD" \
          --define "_sourcedir $top/SOURCES" \
          --define "_specdir $top/SPECS" \
          --define "_rpmdir $top/RPMS" \
          --define "_srcrpmdir $top/SRPMS" \
          --define "buildroot $top/BUILDROOT" \
          -bb "$top/SPECS/lucy-ca.spec"
        find "$top/RPMS" -name '*.rpm' -exec cp {} "$out/" \;
        rm -rf "$top"
        runHook postInstall
  '';

  meta = {
    description = "Fedora/RHEL package for Lucy's homelab CA root certificate";
    platforms = lib.platforms.all;
  };
}
