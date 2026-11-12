# Working on this repository

## Layout

- `flake.nix` declares inputs and loads `flake/default.nix`. The `flake/` modules
  own host registration, packages, checks, development tools, topology, deployment
  and NixFleet metadata. CLI app definitions remain in `flake/apps.nix`.
- `hosts/<name>/configuration.nix` selects the complete NixOS module stack,
  including external input modules; `default.nix` retains the local hardware,
  host settings and microVM imports. `profiles/` composes shared NixOS settings;
  `home/` composes Home Manager. The optional installer build lives beside its
  configuration in `hosts/pxe-desktop/boot.nix`.
- `data/` holds roles, bundles, presets and declarative host/service settings.
- `modules/` defines configurable features; `lib/` contains reusable helpers.
- `pkgs/<name>/` keeps local package code and support files together.
- `tests/` contains repository/module/integration checks.
- `nixfleet/` owns its Go API/agent/CLI, frontend, packaging and generated metadata.
- `nixbsd/` is an independent experimental flake. Keep its inputs/lockfile isolated
  and follow its [disk-safety instructions](nixbsd/README.md).
- `docs/` and `wiki/` are LaTeX books; build the PDFs with `just docs-pdf` / `just wiki-pdf`.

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
NixFleet's Go packages expose the shared unit suite as `passthru.tests.unit`:

```sh
nix build .#nixfleet-api.tests.unit
nix build .#nixfleet-web
just check-full
```

Keep cheap package tests in `checkPhase`; expose downstream/integration checks
separately when appropriate. `checks` remains the flake's CI entry point.
Add regression coverage for functional changes, not just successful evaluation.

[RFC 140](https://github.com/NixOS/rfcs/blob/master/rfcs/0140-simple-package-paths.md)
defines `pkgs/by-name/<shard>/<name>/package.nix` **inside nixpkgs**. It does not
mandate a directory layout for NixOS configurations. This small repository keeps
its existing local package directories rather than adding unnecessary shards.
The layout above is a repository convention, not an RFC requirement.

## Safety and generated output

- Rebuild/deploy commands activate real machines. Tests and formatting do not
  authorize deployment, partitioning, service enrollment or secret rotation.
- Preserve public flake output names and existing uncommitted work during cleanup.
- Never commit private keys or plaintext credentials. Public CA certificates and
  SSH public keys are not private keys; see [secrets](docs/secrets.tex).
- Change the Nix sources for NixFleet metadata and topology diagrams, not their
  generated JSON/SVG copies. CI refreshes those artifacts.
- Keep build products outside source directories or ignored; do not delete
  unfamiliar files merely because they are untracked.
