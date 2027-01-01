# Working on this repository

## Layout

- `flake.nix` declares inputs and loads `flake/default.nix`. The `flake/` modules
  own host registration, packages, checks, development tools, topology and
  deployment. CLI app definitions remain in `flake/apps.nix`.
- `hosts/<name>/configuration.nix` selects the complete NixOS module stack,
  including external input modules; `default.nix` retains the local hardware,
  host settings and microVM imports. `profiles/` composes shared NixOS settings;
  `home/` composes Home Manager. The optional installer build lives beside its
  configuration in `hosts/pxe-desktop/boot.nix`.
- `data/` holds roles, bundles, presets and declarative host/service settings.
- `modules/` defines configurable features; `lib/` contains reusable helpers.
- `pkgs/<name>/` keeps local package code and support files together.
- `tests/` contains repository/module/integration checks.
- `nixbsd/` is an independent experimental flake. Keep its inputs/lockfile isolated
  and follow its [disk-safety instructions](nixbsd/README.md).
- `docs/topology/` holds generated nix-topology SVGs (CI); the handbook is the
  live DokuWiki page set in `hosts/mireo/wiki-pages/`.

Add hosts with `just new-host`; the generator updates `flake/hosts.nix`, not the
root flake. Deployment stays explicit in `flake/deploy.nix`. Keep host-specific
module selection under `hosts/` and reusable feature definitions under `modules/`.

## Nix conventions and official RFCs

This repository opts into the standard format from accepted
[RFC 166](https://github.com/NixOS/rfcs/blob/master/rfcs/0166-nix-formatting.md),
using `nixfmt` pinned by the root `flake.lock`. Neovim's Nix formatter uses the
same tool. `.editorconfig` supplies the basic whitespace conventions.

```sh
nix develop
just fmt
just fmt-check
just lint
just check-light
nix build .#checks.x86_64-linux.formatting .#checks.x86_64-linux.repository
```

The repository check also runs `statix` with `statix.toml`, so CI enforces lint
alongside the formatter and scaffolding regressions.

Formatting only visits tracked Nix source below the current directory. It skips
symlinks and generated `hardware-configuration.nix` files, and does not traverse
private or untracked build/vendor directories. Stage new source paths with
`git add -N <path>` before flake evaluation or formatting. Do not stage secrets.

Following the opt-in package testing convention in accepted
[RFC 119](https://github.com/NixOS/rfcs/blob/master/rfcs/0119-testing-conventions.md),
packages expose their unit suite as `passthru.tests.unit` where applicable:

```sh
just check-full
```

Keep cheap package tests in `checkPhase`; expose downstream/integration checks
separately when applicable. `checks` remains the flake's CI entry point.
Add regression coverage for functional changes, not just successful evaluation.

[RFC 140](https://github.com/NixOS/rfcs/blob/master/rfcs/0140-simple-package-paths.md)
defines `pkgs/by-name/<shard>/<name>/package.nix` **inside nixpkgs**. It does not
mandate a directory layout for NixOS configurations. This small repository keeps
its existing local package directories rather than adding unnecessary shards.
The layout above is a repository convention, not an RFC requirement.

Beyond Nix RFCs, this repository follows three public standards:

- [SemVer 2.0.0](https://semver.org/spec/v2.0.0.html) for the single
  repository version in `version.nix` (MAJOR = breaking, MINOR =
  compatible addition, PATCH = fix/docs; plus a codename in
  `versionName` that changes on every MAJOR/MINOR bump).
- [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) for
  `CHANGELOG.md` — the `repository` check fails if the version in
  `version.nix` has no matching changelog heading.
- [Conventional Commits](https://www.conventionalcommits.org/) for
  commit/PR titles: `type(scope): summary` with `type` one of
  `feat|fix|refactor|docs|test|chore|perf`.

## Pull requests (conditions)

PRs target the `unstable` branch, one topic per PR, titled in
Conventional-Commits style. Before merge, all of these must hold
(the `.github/pull_request_template.md` checklist mirrors them —
keep both in sync when changing conditions):

1. **Changelog**: user-visible changes have an entry under
   `[Unreleased]` in `CHANGELOG.md`; MAJOR/MINOR/PATCH bumps update
   `version.nix` (`version`, `codename`, `date`) in the same PR.
2. **Format/lint**: `nix fmt -- --check` (RFC 166) and `statix check`
   clean.
3. **Checks**: `just check-light` green; for module/host changes also
   `nix build .#checks.x86_64-linux.repository` and the relevant
   integration check. New behaviour ships a regression test
   (RFC 119 for packages).
4. **Both hosts evaluate**: p53 and mireo toplevels eval cleanly when
   shared modules/profiles/data changed.
5. **No secrets**: no plaintext credentials/keys, no committed
   `result*` links; encrypted sops files only.
6. **Rollback stated**: default rollback is reverting the merge
   commit (auto-deploy then redeploys the previous closures);
   stateful changes must document what a revert does *not* undo.

## Releasing & auto-deploy

- `unstable` is the integration branch (all PRs land here, CI checks
  run). `master` is the promoted, deployed state: promote by
  fast-forwarding after green CI on `unstable`.
- On every push to `unstable` or `master`, `.woodpecker/deploy.yml`
  first builds `.#full-ci-checks`; only if that passes does it build
  p53+mireo, push them to the `meow` Cachix and activate them via
  Cachix Deploy. Nothing deploys on red CI or from PR branches.
- Opt out per commit with `[skip deploy]` in the merge/commit title
  (docs-only changes; `[skip ci]` also skips, e.g. topology bot
  commits). Required secrets (`cachix_auth_token`,
  `cachix_activate_token`) are Woodpecker repo secrets.
- Emergency/manual path when the pipeline is not wanted:
  `.woodpecker/cache-deploy.yml` (manual, master).

## Safety and generated output

- Rebuild/deploy commands activate real machines. Tests and formatting do not
  authorize deployment, partitioning, service enrollment or secret rotation.
- Preserve public flake output names and existing uncommitted work during cleanup.
- Never commit private keys or plaintext credentials. Public CA certificates and
  SSH public keys are not private keys; see [secrets](hosts/mireo/wiki-pages/referenz/).
- Change the Nix sources for topology diagrams, not their generated SVG copies.
  CI refreshes those artifacts.
- Keep build products outside source directories or ignored; do not delete
  unfamiliar files merely because they are untracked.
