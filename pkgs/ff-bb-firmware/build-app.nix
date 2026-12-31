# ff-bb-build app: assemble lucy's custom Falter firmware image.
#
# Runs on the host (x86_64 Linux), not in the Nix sandbox: the
# OpenWrt ImageBuilder downloads .apk packages from the mirrors at
# image-assembly time, which a sandboxed derivation cannot do.
# Replicates the relevant parts of freifunk-berlin/falter-builter
# (feed key/URL, packageset, wpad-mesh swap, DISABLED_SERVICES)
# and merges our declarative overlay (default.nix) into FILES=.
#
# Refuses to build while data/hosts/ff-bb/settings.nix still has
# null target/profile or an incomplete Freifunk IP allocation —
# those facts must come from the real device / allocation mail.
{
  lib,
  pkgs,
  nodeConfig ? null,
}:
let
  cfg =
    let
      defaults = import ../../data/hosts/ff-bb/settings.nix { inherit lib; };
    in
    lib.recursiveUpdate defaults (if nodeConfig == null then { } else nodeConfig);
  overlay = pkgs.callPackage ./. { inherit nodeConfig; };
  feedBranch = if lib.hasPrefix "1.6." cfg.falterVersion then "1.6.0-snapshot" else "snapshot";
  anyRadio = lib.any (r: r.meshIp != null) (lib.attrValues cfg.radios);
  complete = cfg.target != null && cfg.profile != null && cfg.clientNetwork != null && anyRadio;
  missing = lib.concatStringsSep " " (
    lib.optional (cfg.target == null) "target"
    ++ lib.optional (cfg.profile == null) "profile"
    ++ lib.optional (cfg.clientNetwork == null) "clientNetwork"
    ++ lib.optional (!anyRadio) "radios.<band>.meshIp"
  );
in
pkgs.writeShellApplication {
  name = "ff-bb-build";
  runtimeInputs = with pkgs; [
    bash
    coreutils
    curl
    diffutils
    file
    findutils
    gawk
    gnugrep
    gnused
    gnumake
    gzip
    patch
    perl
    python3
    gnutar
    rsync
    unzip
    wget
    xz
    zstd
  ];
  text = ''
    set -euo pipefail

    target='${lib.optionalString (cfg.target != null) cfg.target}'
    profile='${lib.optionalString (cfg.profile != null) cfg.profile}'
    falter_version='${cfg.falterVersion}'
    openwrt_release='${cfg.openwrtRelease}'
    variant='${cfg.variant}'
    feed_branch='${feedBranch}'
    overlay='${overlay}'
    extra_packages='${lib.concatStringsSep " " (cfg.extraPackages or [ ])}'

    # CLI overrides: ff-bb-build [target] [profile]
    if [ -n "''${1:-}" ]; then target="$1"; fi
    if [ -n "''${2:-}" ]; then profile="$2"; fi

    if [ -z "$target" ] || [ -z "$profile" ]; then
      echo "ff-bb-build: target/profile not set." >&2
      echo "  Missing in data/hosts/ff-bb/settings.nix: ${missing}" >&2
      echo "  Read them off the device once it is on the LAN:" >&2
      echo "    ssh root@10.8.0.193 'cat /tmp/sysinfo/model'" >&2
      echo "  (...or pass them explicitly: ff-bb-build <target> <profile>)" >&2
      exit 1
    fi
    ${
      if complete then
        ""
      else
        ''
          echo "ff-bb-build: WARNING: incomplete Freifunk allocation in data file (clientNetwork and/or radios.<band>.meshIp null)." >&2
          echo "  Building a bootstrap image: the setup wizard will run on" >&2
          echo "  first boot. Fill data/hosts/ff-bb/settings.nix before flashing" >&2
          echo "  a node meant to be declarative." >&2
        ''
    }

    orig_pwd="$PWD"
    work="''${XDG_CACHE_HOME:-$HOME/.cache}/ff-bb-firmware/$target/$profile"
    outdir="''${FFBB_OUT:-$orig_pwd/result-ff-bb}"
    mirror='https://mirror.berlin.freifunk.net/downloads.openwrt.org'
    feedmirror='https://firmware.berlin.freifunk.net'

    mkdir -p "$work" "$outdir"
    cd "$work"

    ibfile=$(curl -fsSL "$mirror/releases/$openwrt_release/targets/$target/sha256sums" \
      | awk '/openwrt-imagebuilder-/ { sub(/^\*/, "", $2); print $2 }' | head -n 1)
    [ -n "$ibfile" ] || { echo "ff-bb-build: no imagebuilder for $target in $openwrt_release" >&2; exit 1; }
    if [ ! -f "$work/$ibfile" ]; then
      curl -fsSL -o "$work/$ibfile" "$mirror/releases/$openwrt_release/targets/$target/$ibfile"
    fi
    chmod -R u+w ib 2>/dev/null || true
    rm -rf ib
    mkdir ib
    tar --zstd -x -f "$work/$ibfile" -C ib --strip-components=1
    cd ib

    info=$(make info 2>/dev/null || true)
    if ! printf '%s\n' "$info" | grep -q "^$profile:"; then
      echo "ff-bb-build: profile '$profile' not found for target $target. Available:" >&2
      printf '%s\n' "$info" | sed -n 's/^\([A-Za-z0-9_-]*\):$/  \1/p' >&2 || true
      exit 1
    fi

    # --- Falter feed setup (mirrors falter-builter for apk era) -----
    arch=$(grep '^CONFIG_TARGET_ARCH_PACKAGES=' .config | cut -d'"' -f2)
    mkdir -p embedded-files/etc/apk/keys embedded-files/etc/apk/repositories.d
    cat >embedded-files/etc/apk/keys/falter.snapshot.pem <<'PEM'
    -----BEGIN PUBLIC KEY-----
    MFYwEAYHKoZIzj0CAQYFK4EEAAoDQgAEE1NSmLpdMjXJpDQki9ziqW3Ve0aIX99t
    uAc1Yn5TexwhBhHsGxUxICHS63pDXYj9xg1AZHlvbEnFrBNrsdjJQQ==
    -----END PUBLIC KEY-----
    PEM
    echo "$feedmirror/feed/$feed_branch/packages/$arch/falter/packages.adb" \
      >embedded-files/etc/apk/repositories.d/falter.list
    echo "$feedmirror/feed/$feed_branch/packages/$arch/falter/packages.adb" >>repositories
    if [ -d keys ]; then
      cp embedded-files/etc/apk/keys/falter.snapshot.pem keys/
    fi
    # NOTE: unlike falter-builter we do NOT rewrite the OpenWrt repos
    # to the FF mirror — its packages.adb index can lag the actual
    # .apk files (404s on luci-*). Upstream index/files are consistent;
    # only the falter feed comes from firmware.berlin.freifunk.net.

    # --- packageset (builter packageset/<ver>/<variant>.txt) ---------
    packages='${
      lib.optionalString (cfg.bigFlash or true) "falter-bigflash "
    }falter-standard -luci-proto-ppp -kmod-ppp -kmod-pppoe -kmod-pppox -ppp -ppp-mod-pppoe'
    defaultpkgs=$(make info 2>/dev/null | grep 'Default Packages' | cut -d: -f2- || true)
    case "$defaultpkgs" in
      *wpad-basic-mbedtls*) packages="-wpad-basic-mbedtls wpad-mesh-mbedtls $packages" ;;
    esac
    [ -n "$extra_packages" ] && packages="$packages $extra_packages"

    # --- embedded files: release stamp, banner, our overlay ----------
    {
      echo "FREIFUNK_DISTRIB_ID='Freifunk Falter'"
      echo "FREIFUNK_RELEASE='$falter_version'"
      echo "FREIFUNK_REVISION='ff-bb-lucy'"
      echo "FREIFUNK_VARIANT='$variant'"
    } >embedded-files/etc/freifunk_release
    cat >embedded-files/etc/banner <<'BANNER'
       _____        _  __             _
      |  ___|      (_)/ _|           | |
      | |_ _ __ ___ _| |_ _   _ _ __ | | __
      |  _| '__/ _ \ |  _| | | | '_ \| |/ /
      | | | | |  __/ | | | |_| | | | |   <
      \_| |_|  \___|_|_|  \__,_|_| |_|_|\_\

     Falter ${cfg.falterVersion} (ff-bb, lucy custom build) ${
       if cfg.target == null then "target?" else cfg.target
     }
     https://wiki.freifunk.net/Berlin:Firmware
     -----------------------------------------------------
     Declarative config: data/hosts/ff-bb/settings.nix in
     lucy dotfiles (`nix run .#ff-bb-build`). Do not edit UCI
     by hand — it is reconciled at every boot by /etc/init.d/ff-bb.
    BANNER
    cp -a "$overlay"/. embedded-files/

    make image PROFILE="$profile" PACKAGES="$packages" \
      DISABLED_SERVICES="olsrd6" FILES=embedded-files \
      EXTRA_IMAGE_NAME="freifunk-falter-$falter_version-ff-bb-lucy"

    find "bin/targets/$target" \( -name '*.bin' -o -name '*.img' -o -name '*.gz' -o -name '*.ubi' \) \
      -exec cp -v {} "$outdir/" \;
    [ -f "bin/targets/$target/profiles.json" ] && cp -v "bin/targets/$target/profiles.json" "$outdir/" || true
    (cd "$outdir" && find . -maxdepth 1 -type f ! -name 'sha256sums.txt' -print0 | sort -z | xargs -0 -r sha256sum >sha256sums.txt)

    echo "ff-bb-build: images in $outdir:"
    ls -lh "$outdir"
    cat <<'NEXT'

    Next steps:
      1. Verify model/target/profile once more (wrong profile = brick).
      2. sysupgrade from an existing Falter/OpenWrt (keep runtime config
         is ignored by our overlay apply; use -n for a clean,
         fully declarative node):
           scp <sysupgrade-image> root@10.8.0.193:/tmp/
           ssh root@10.8.0.193 'sysupgrade -n /tmp/<sysupgrade-image>'
         Factory image only for the first flash from stock firmware.
      3. After reboot the node reconciles itself at every boot via
         /etc/init.d/ff-bb (/usr/lib/ff-bb/apply.sh).
    NEXT
  '';
  meta = {
    description = "Build lucy's custom Falter firmware for ff-bb";
    mainProgram = "ff-bb-build";
  };
}
