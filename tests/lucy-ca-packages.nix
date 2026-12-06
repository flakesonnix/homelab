{
  pkgs,
  self,
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  deb = self.packages.${system}.lucy-ca-deb;
  rpm = self.packages.${system}.lucy-ca-rpm;
in
pkgs.runCommand "lucy-ca-packages-check"
  {
    nativeBuildInputs = [
      pkgs.dpkg
      pkgs.rpm
      pkgs.gnutar
    ];
  }
  ''
    deb=$(find ${deb} -name '*.deb' | head -1)
    test -n "$deb"
    dpkg-deb --contents "$deb" | grep -q './usr/local/share/ca-certificates/lucy-ca.crt'
    dpkg-deb --ctrl-tarfile "$deb" | tar -xO ./postinst | grep -q 'update-ca-certificates'
    dpkg-deb --ctrl-tarfile "$deb" | tar -xO ./postrm | grep -q 'update-ca-certificates'

    rpm=$(find ${rpm} -name '*.rpm' | head -1)
    test -n "$rpm"
    rpm -qlp "$rpm" | grep -q '/etc/pki/ca-trust/source/anchors/lucy-ca.crt'
    rpm -qp --scripts "$rpm" | grep -q 'update-ca-trust'

    echo 'PASS: Ubuntu (.deb) and Fedora (.rpm) CA trust-anchor packages'
    touch $out
  ''
