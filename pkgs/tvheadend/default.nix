{
  lib,
  stdenv,
  fetchFromGitHub,

  # buildtime
  makeWrapper,
  pkg-config,
  python3,
  which,

  # runtime
  avahi,
  bzip2,
  dbus,
  dtv-scan-tables,
  ffmpeg_6,
  gettext,
  gnutar,
  gzip,
  libiconv,
  openssl,
  uriparser,
  zlib,
}:
# Vendored: tvheadend was dropped from nixpkgs (no package/module upstream
# anymore), so mireo builds the last release from source here. Based on the
# removed nixpkgs derivation (pkgs/servers/tvheadend, 23.11), bumped to the
# final upstream tag v4.3 and ffmpeg_6. If a future nixpkgs ships tvheadend
# again, delete this and point services.tvheadend.package at pkgs.tvheadend.
let
  version = "4.3";
in
stdenv.mkDerivation {
  pname = "tvheadend";
  inherit version;

  src = fetchFromGitHub {
    owner = "tvheadend";
    repo = "tvheadend";
    rev = "v${version}";
    hash = "sha256-ieZszFxnCyFJc/r/+FPJ/irwg5CyO8/lJLa6uPVFE9I=";
  };

  outputs = [
    "out"
    "man"
  ];

  nativeBuildInputs = [
    makeWrapper
    pkg-config
    python3
    which
  ];

  buildInputs = [
    avahi
    bzip2
    dbus
    ffmpeg_6 # depends on libav
    gettext
    gzip
    libiconv
    openssl
    uriparser
    zlib
  ];

  enableParallelBuilding = true;

  env.NIX_CFLAGS_COMPILE = toString [
    # Upstream's Makefile forces -std=c23 (GCC 15+ default): `bool`
    # became a keyword there, breaking `int bool;` in htsmsg.h. The
    # stdenv wrapper appends NIX_CFLAGS_COMPILE last, so gnu11 wins.
    "-std=gnu11"
    # Header-defined tentative globals (tvh_inputs & friends) predate
    # GCC 10's -fno-common default; upstream's fno-common PR never
    # landed in a release.
    "-fcommon"
  ];

  configureFlags = [
    # disable dvbscan, as having it enabled causes a network download which
    # cannot happen during build.  We now include the dtv-scan-tables ourselves
    "--disable-dvbscan"
    "--disable-bintray_cache"
    "--disable-ffmpeg_static"
    # incompatible with our libhdhomerun version
    "--disable-hdhomerun_client"
    "--disable-hdhomerun_static"
    "--disable-libx264_static"
    "--disable-libx265_static"
    "--disable-libvpx_static"
    "--disable-libtheora_static"
    "--disable-libvorbis_static"
    "--disable-libfdkaac_static"
    "--disable-libmfx_static"
  ];

  preConfigure = ''
    patchShebangs ./configure

    # GCC 16 turns new warnings into -Werror failures all over the
    # unmaintained upstream tree; keep warnings, drop error-ness.
    substituteInPlace Makefile --replace-fail "-Werror" "-Wno-error"

    # FRITZ!Box SAT>IP deviates from spec for DVB-C: freq in MHz and
    # sr in kHz, else SETUP answers 403 (verified live against
    # 192.168.178.1:554 — kHz/Hz values always 403, MHz/kHz always
    # 200). Our only SAT>IP server is the box, so patch the DVB-C
    # dialer block (unique via the sr line) accordingly.
    sed -i '/DVB_SYS_DVBC_ANNEX_A/,/symbol_rate/{s|dmc_fe_freq / 1000|dmc_fe_freq / 1000000|; s|symbol_rate)|symbol_rate / 1000)|}' \
      src/input/mpegts/satip/satip_rtsp.c
    grep -q "dmc_fe_freq / 1000000" src/input/mpegts/satip/satip_rtsp.c

    substituteInPlace src/config.c \
      --replace /usr/bin/tar ${gnutar}/bin/tar

    substituteInPlace src/input/mpegts/scanfile.c \
      --replace /usr/share/dvb ${dtv-scan-tables}/share/dvbv5

    # the version detection script `support/version` reads this file if it
    # exists, so let's just use that
    echo ${version} > rpm/version
  '';

  postInstall = ''
    wrapProgram $out/bin/tvheadend \
      --prefix PATH : ${lib.makeBinPath [ bzip2 ]}
  '';

  meta = with lib; {
    description = "TV streaming server and digital video recorder";
    longDescription = ''
      Tvheadend is a TV streaming server for Linux supporting DVB-S,
      DVB-S2, DVB-C, DVB-T, ATSC, IPTV, SAT>IP and other formats
      through the unix pipe as input sources.
    '';
    homepage = "https://tvheadend.org";
    license = licenses.gpl3Only;
    platforms = platforms.unix;
    mainProgram = "tvheadend";
  };
}
