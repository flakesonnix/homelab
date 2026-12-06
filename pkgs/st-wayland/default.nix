{
  lib,
  stdenv,
  fetchFromGitHub,
  pkg-config,
  wayland-scanner,
  wayland-protocols,
  wayland,
  libxkbcommon,
  cairo,
  fontconfig,
  freetype,
  harfbuzz,
  ncurses,
  dejavu_fonts,
  liberation_ttf,
  freefont_ttf,
  noto-fonts,
  makeFontsConf,
  runtimeShell,
  xdg-utils,
  writeText,
  settings ? { },
}:
let
  # Accept Alacritty's appearance settings so both terminals follow Stylix.
  appearance = lib.recursiveUpdate {
    font = {
      normal.family = "Iosevka";
      size = 13.0;
    };
    window = {
      padding = {
        x = 16;
        y = 16;
      };
      opacity = 0.9;
    };
    scrolling = {
      history = 10000;
      multiplier = 3;
    };
    cursor = {
      blink_interval = 450;
      style = {
        shape = "Beam";
        blinking = "On";
      };
    };
    colors = {
      primary = {
        background = "#16121b";
        foreground = "#f2ddf5";
      };
      cursor = {
        text = "#16121b";
        cursor = "#ff7de9";
      };
      selection = {
        text = "#fff7ff";
        background = "#57386e";
      };
      normal = {
        black = "#16121b";
        red = "#ff7bb0";
        green = "#9cf6c8";
        yellow = "#ff9df2";
        blue = "#c69bff";
        magenta = "#ff7de9";
        cyan = "#7df9ff";
        white = "#f2ddf5";
      };
      bright = {
        black = "#57386e";
        red = "#ff7bb0";
        green = "#9cf6c8";
        yellow = "#ff9df2";
        blue = "#c69bff";
        magenta = "#ff7de9";
        cyan = "#7df9ff";
        white = "#fff7ff";
      };
    };
  } settings;
  colorOrder = [
    "black"
    "red"
    "green"
    "yellow"
    "blue"
    "magenta"
    "cyan"
    "white"
  ];
  palette =
    map (name: appearance.colors.normal.${name}) colorOrder
    ++ map (name: appearance.colors.bright.${name}) colorOrder;
  cursorStyle =
    {
      Block = 1;
      Underline = 3;
      Beam = 5;
    }
    .${appearance.cursor.style.shape}
    + (if appearance.cursor.style.blinking == "On" then 0 else 1);
  colorsHeader = writeText "st-colors.h" ''
    static const char *colorname[] = {
      ${lib.concatMapStringsSep ",\n  " builtins.toJSON palette},
      [255] = 0,
      ${builtins.toJSON appearance.colors.primary.background},
      ${builtins.toJSON appearance.colors.primary.foreground},
      ${builtins.toJSON appearance.colors.cursor.cursor},
      ${builtins.toJSON appearance.colors.cursor.text},
      ${builtins.toJSON appearance.colors.selection.background},
      ${builtins.toJSON appearance.colors.selection.text},
    };
  '';
in
stdenv.mkDerivation {
  pname = "st-wayland";
  version = "0.9.3-unstable-2026-10-26";

  # Native wl_shm/xdg-shell backend, not an XWayland wrapper around pkgs.st.
  src = fetchFromGitHub {
    owner = "k6k6";
    repo = "st-wayland";
    rev = "5b51216a569dab345037bab4de3c10cb9403f501";
    hash = "sha256-3nL8CI0l4BR+BHlEF2zfaxAT0Vpdk/mUJeqO40Evpb8=";
  };

  outputs = [
    "out"
    "terminfo"
  ];
  strictDeps = true;
  nativeBuildInputs = [
    pkg-config
    wayland-scanner
    ncurses
  ];
  buildInputs = [
    wayland
    libxkbcommon
    cairo
    fontconfig
    freetype
    harfbuzz
    wayland-protocols
  ];

  postPatch = ''
    # Each scanner invocation writes both outputs; do not run it twice in -j builds.
    substituteInPlace Makefile \
      --replace-fail '-protocol.c: $(PROTODIR)' '-protocol.c &: | $(PROTODIR)'
    # Ignore the author's checked-in personal headers and X11 helper commands.
    cp patches.def.h patches.h
    substituteInPlace patches.h \
      --replace-fail '#define EXTERNALPIPE_PATCH 1' '#define EXTERNALPIPE_PATCH 0' \
      --replace-fail '#define EXTERNALPIPEIN_PATCH 1' '#define EXTERNALPIPEIN_PATCH 0' \
      --replace-fail '#define BLINKING_CURSOR_PATCH 0' '#define BLINKING_CURSOR_PATCH 1' \
      --replace-fail '#define SELECTION_COLORS_PATCH 0' '#define SELECTION_COLORS_PATCH 1'
    cp config.def.h config.h
    substituteInPlace config.h \
      --replace-fail 'Maple Mono NF CN:size=12.4' '${appearance.font.normal.family}:size=${toString appearance.font.size}' \
      --replace-fail '"/bin/zsh"' '"${runtimeShell}"' \
      --replace-fail '"xdg-open"' '"${lib.getExe' xdg-utils "xdg-open"}"' \
      --replace-fail 'static uint url_opener_modkey = XK_ANY_MOD;' 'static uint url_opener_modkey = ControlMask;' \
      --replace-fail 'float alpha = 0.8;' 'float alpha = ${toString appearance.window.opacity};' \
      --replace-fail 'static int borderpx = 2;' 'static int borderpx = ${toString appearance.window.padding.x};' \
      --replace-fail 'static unsigned int blinktimeout = 800;' 'static unsigned int blinktimeout = ${toString appearance.cursor.blink_interval};' \
      --replace-fail 'static unsigned int cursorstyle = 1;' 'static unsigned int cursorstyle = ${toString cursorStyle};' \
      --replace-fail 'unsigned int defaultbg = 258;' 'unsigned int defaultbg = 256;' \
      --replace-fail 'unsigned int defaultfg = 259;' 'unsigned int defaultfg = 257;' \
      --replace-fail 'unsigned int defaultcs = 256;' 'unsigned int defaultcs = 258;' \
      --replace-fail 'unsigned int defaultrcs = 257;' 'unsigned int defaultrcs = 259;' \
      --replace-fail 'unsigned int selectionfg = 258;' 'unsigned int selectionfg = 261;' \
      --replace-fail 'unsigned int selectionbg = 259;' 'unsigned int selectionbg = 260;' \
      --replace-fail 'static int ignoreselfg = 1;' 'static int ignoreselfg = 0;' \
      --replace-fail '{ ControlMask,            XKB_KEY_b,         kscrollup,' \
        '{ ShiftMask,              XKB_KEY_Prior,     kscrollup,' \
      --replace-fail '{ ControlMask,            XKB_KEY_f,         kscrolldown,' \
        '{ ShiftMask,              XKB_KEY_Next,      kscrolldown,'
    grep -Fq 'static const char *colorname[] = {' config.h
    sed -i '/^static const char \*colorname\[\] = {/,/^};/c\#include "colors.h"' config.h
    cp ${colorsHeader} colors.h
    substituteInPlace st.h \
      --replace-fail '#define HISTSIZE      2000' '#define HISTSIZE      ${toString appearance.scrolling.history}'
    sed -i '/Button[45], kscroll/s/{.i = 1}/{.i = ${toString appearance.scrolling.multiplier}}/' config.h
    substituteInPlace st.desktop \
      --replace-fail 'Name=st' 'Name=st (Wayland)' \
      --replace-fail 'implementation for X' 'implementation for Wayland'
    cat >> st.desktop <<'EOF'
    X-TerminalArgExec=-e
    X-TerminalArgTitle=-t
    X-TerminalArgAppId=-c
    EOF
  '';

  # Never use the source's -march=native: store outputs must be reproducible.
  makeFlags = [
    "CC=${stdenv.cc.targetPrefix}cc"
    "CFLAGS=-O2"
    "LDFLAGS="
    "WAYLAND_SCANNER=wayland-scanner"
    "WAYLAND_PROTOCOLS=${wayland-protocols}/share/wayland-protocols"
  ];
  enableParallelBuilding = true;

  doCheck = true;
  FONTCONFIG_FILE = makeFontsConf {
    fontDirectories = [
      dejavu_fonts
      liberation_ttf
      freefont_ttf
      noto-fonts
    ];
  };
  checkPhase = ''
    runHook preCheck
    export XDG_CACHE_HOME="$TMPDIR/font-cache"
    mkdir -p "$XDG_CACHE_HOME"
    sh tools/hb_face_lifetime_test.sh
    sh tools/shape_cache_test.sh
    runHook postCheck
  '';

  preInstall = ''
    export TERMINFO=$terminfo/share/terminfo
    mkdir -p "$TERMINFO" "$out/nix-support"
    echo "$terminfo" > "$out/nix-support/propagated-user-env-packages"
  '';
  installFlags = [ "PREFIX=$(out)" ];
  postInstall = ''
    substituteInPlace "$out/share/applications/st.desktop" \
      --replace-fail 'Exec=st' "Exec=$out/bin/st"
  '';

  passthru = { inherit appearance; };

  meta = {
    description = "st 0.9.3 with a native Wayland backend";
    homepage = "https://github.com/k6k6/st-wayland";
    # The enabled SIXEL implementation is GPL-3.0-or-later; st itself is MIT.
    license = [
      lib.licenses.mit
      lib.licenses.gpl3Plus
    ];
    platforms = lib.platforms.linux;
    mainProgram = "st";
  };
}
