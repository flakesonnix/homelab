<!--
PR conditions for this repo. Keep the title Conventional-Commits style:
  type(scope): summary        e.g. feat(mireo): add xyz VM
Types: feat fix refactor docs test chore perf
Base branch: unstable. One topic per PR.
-->

## What & why

<!-- What changes, why. Link hosts/modules touched. -->

## Type

- [ ] feat (new module/host/option/feature → MINOR)
- [ ] fix
- [ ] refactor (behaviour-preserving)
- [ ] docs / test / chore (→ PATCH)

## Mandatory checklist

- [ ] **CHANGELOG**: entry added under `[Unreleased]` in `CHANGELOG.md`
      for anything user-visible; version bumped in `version.nix`
      (MAJOR = breaking, MINOR = compatible addition, PATCH = fix/docs)
      with matching `## [<version>]` heading — the `repository` check
      enforces the match.
- [ ] **Format**: `just fmt` / `nix fmt -- --check` clean (RFC 166, nixfmt).
- [ ] **Lint**: `just lint` (statix) clean.
- [ ] **Checks**: `just check-light` green; if modules/hosts changed,
      also `nix build .#checks.x86_64-linux.repository` and, for
      behaviour changes, the relevant `builders-*` / integration check.
      New/changed package logic ships a regression test
      (RFC 119: unit suite in `passthru.tests.unit` or `checks`).
- [ ] **Both hosts still evaluate** if shared modules/profiles/data
      were touched: `nix eval .#nixosConfigurations.mireo.config.system.build.toplevel.outPath`
      and the `p53` equivalent.
- [ ] **No secrets**: no plaintext keys/tokens/passwords, no
      `hosts/*/secrets.yaml` plaintext, no committed `result*` links.
      Encrypted sops files only.
- [ ] **Auto-deploy aware**: merging to `unstable`/`master` deploys
      p53+mireo automatically once all checks pass
      (`.woodpecker/deploy.yml`). Add `[skip deploy]` to the merge
      title for docs-only or intentionally undeployed changes.
- [ ] **Docs**: `CONTRIBUTING.md` / wiki pages updated if commands,
      layout or behaviour changed.

## Breaking changes (if any)

<!-- Migration steps for every host/user. Bump MAJOR in version.nix.
     If none: write "none". -->

## Rollback

<!-- Default: revert the merge commit and push — auto-deploy rolls
     both hosts back. Note anything stateful (data formats, secrets,
     partitions) that a plain revert does NOT undo. -->
