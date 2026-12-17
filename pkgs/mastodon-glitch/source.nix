# Generated for glitch-soc/mastodon (Mastodon Glitch Edition).
{
  fetchFromGitHub,
  applyPatches,
  patches ? [ ],
}:
let
  version = "4.7.6";
in
applyPatches {
  src = fetchFromGitHub {
    owner = "glitch-soc";
    repo = "mastodon";
    rev = "v${version}";
    hash = "sha256-nmpn64RIOcLqHXZxxmdrJe2F6D6/7pujseKzoPdQApA=";
    passthru = {
      inherit version;
      yarnHash = "sha256-Wo5a8ESc0VTVMpWU12APvDLd4qG592rsA+m1HdjmGqI=";
      yarnMissingHashes = ./missing-hashes.json;
    };
  };
  inherit patches;
}
