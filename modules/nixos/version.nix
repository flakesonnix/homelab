# Writes the repository version name (version.nix at the repo root —
# the single source of truth for the whole repo, see CHANGELOG.md) to
# /etc/lucy-version on every host that imports the module aggregator.
# Enabled by default; set lucy.version.enable = false to opt out.
{
  lib,
  config,
  ...
}:
let
  repoVersion = import ../../version.nix;
in
{
  options.lucy.version.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Write the repository version name to /etc/lucy-version.";
  };

  config = lib.mkIf config.lucy.version.enable {
    assertions = [
      {
        assertion = repoVersion.version != "";
        message = "lucy.version: version.nix has an empty version — set it (see CHANGELOG.md).";
      }
    ];

    environment.etc."lucy-version".text = "${repoVersion.versionName}\n";
  };
}
