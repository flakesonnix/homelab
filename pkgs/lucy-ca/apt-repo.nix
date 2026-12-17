{
  pkgs,
  lib,
  stdenv,
}:
let
  deb = pkgs.callPackage ./deb.nix { };
in
stdenv.mkDerivation {
  pname = "lucy-ca-apt-repo";
  inherit (deb) version;

  nativeBuildInputs = with pkgs; [
    apt # apt-ftparchive
    dpkg # dpkg-scanpackages
    xz
  ];
  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/pool/main/l/lucy-ca" "$out/dists/stable/main/binary-all"
    cp ${deb}/lucy-ca_${deb.version}_all.deb "$out/pool/main/l/lucy-ca/"
    (
      cd "$out"
      dpkg-scanpackages pool /dev/null > dists/stable/main/binary-all/Packages
      gzip -9k dists/stable/main/binary-all/Packages
      xz -9k dists/stable/main/binary-all/Packages
      apt-ftparchive \
        -o APT::FTPArchive::Release::Origin=Lucy \
        -o APT::FTPArchive::Release::Label=Lucy \
        -o APT::FTPArchive::Release::Suite=stable \
        -o APT::FTPArchive::Release::Codename=stable \
        -o APT::FTPArchive::Release::Architectures=all \
        -o APT::FTPArchive::Release::Components=main \
        -o APT::FTPArchive::Release::Description=Lucy-homelab-CA-package-repository \
        release dists/stable > dists/stable/Release
    )
    runHook postInstall
  '';

  meta = {
    description = "Minimal apt repository serving the public lucy-ca trust anchor";
    platforms = lib.platforms.all;
  };
}
