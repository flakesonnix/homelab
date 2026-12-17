# Keep the server current without updating unrelated flake inputs.
# Retain nixpkgs' builder, database-permissions patch and service wrapper.
{
  uptime-kuma,
  fetchFromGitHub,
  fetchNpmDeps,
}:
uptime-kuma.overrideAttrs (
  finalAttrs: _previousAttrs: {
    version = "2.5.13";
    src = fetchFromGitHub {
      owner = "louislam";
      repo = "uptime-kuma";
      tag = finalAttrs.version;
      hash = "sha256-4pmSkrEa4YdIyNuxfY1umt1QKYqpQX3O7ZUEqH1f6ws=";
    };
    npmDepsHash = "sha256-zwTMcKE9H6uQYtBhsPgjoi00NQ4rzj2o3DRtVI3OQbo=";
    npmDeps = fetchNpmDeps {
      name = "uptime-kuma-${finalAttrs.version}-npm-deps";
      inherit (finalAttrs) src;
      hash = finalAttrs.npmDepsHash;
    };
  }
)
