# Single source of truth for the repository version.
#
# Scheme: SemVer 2.0.0 (https://semver.org) — see CHANGELOG.md for the
# bump rules and the release history. Every host, module, package and
# flake output in this repo inherits this one version; there are no
# per-module versions. The repository check fails if CHANGELOG.md has
# no matching heading, so bump `version` + `CHANGELOG.md` together.
let
  # MAJOR = breaking change (option/host/output removed or renamed,
  #         incompatible data-model or stateVersion change)
  # MINOR = backwards-compatible addition (new module, host, option)
  # PATCH = fix, docs, behaviour-preserving refactor
  version = "1.0.0";

  # One lowercase word. Must change on every MAJOR/MINOR bump,
  # may stay the same on PATCH bumps.
  codename = "foundation";

  # Release date (ISO 8601) of the current version. Update on every bump.
  date = "2027-01-01";
in
{
  inherit version codename date;
  versionName = "v${version} ${codename}";
}
