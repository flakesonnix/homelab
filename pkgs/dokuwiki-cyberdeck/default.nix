{ pkgs }:
pkgs.runCommand "cyberdeck" { } ''
  # Retain upstream accessibility, editor, media manager and mobile behaviour.
  cp -r ${pkgs.dokuwiki}/share/dokuwiki/lib/tpl/dokuwiki "$out"
  chmod -R u+w "$out"
  cp ${./cyberdeck.css} "$out/css/cyberdeck.css"
  cp ${./logo.svg} "$out/images/logo.svg"
  cp ${./template.info.txt} "$out/template.info.txt"
  cp ${./header.html} "$out/header.html"
  # Keep the logo's home link inside the selected language.
  substituteInPlace "$out/tpl_header.php" \
    --replace-fail 'wl(),' 'wl($conf["lang"] === "de" ? "start" : "en:start"),'
  # Distribute only the public, fingerprint-checked trust anchor.
  mkdir -p "$out/downloads"
  cp ${
    (pkgs.callPackage ../lucy-ca { })
  }/share/ca-certificates/lucy-ca.crt "$out/downloads/lucy-ca.crt"
  python=${pkgs.python3}/bin/python3
  "$python" - "$out/style.ini" ${./palette.ini} <<'PY'
  import configparser
  import sys

  style = configparser.ConfigParser(interpolation=None)
  style.read(sys.argv[1])
  style.read(sys.argv[2])
  # DokuWiki emits "all" after "screen": override upstream mobile rules too.
  # The file itself is screen-scoped so the print stylesheet stays intact.
  style["stylesheets"]["css/cyberdeck.css"] = "all"
  with open(sys.argv[1], "w") as output:
      style.write(output)
  PY
''
