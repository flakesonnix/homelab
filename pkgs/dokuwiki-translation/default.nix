{ pkgs }:
let
  source = pkgs.fetchFromGitHub {
    owner = "splitbrain";
    repo = "dokuwiki-plugin-translation";
    rev = "1b65306a38f1b5fd939f347eea03e7d07738c17b";
    hash = "sha256-IyilIUmr1qTyT9LnJYLKpAaRLMC9CHMVf8SI9cSrEj8=";
  };
in
pkgs.runCommand "translation" { nativeBuildInputs = [ pkgs.php84 ]; } ''
  find ${source} -type f -name '*.php' -print0 | xargs -0 -n1 php --syntax-check
  mkdir -p "$out"
  cp -r ${source}/. "$out/"
''
