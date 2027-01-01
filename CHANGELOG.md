# Changelog

All notable changes to this repository are documented here.
Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
versioning: [SemVer 2.0.0](https://semver.org/spec/v2.0.0.html).

## Versioning

One version for everything — hosts, modules, packages and flake
outputs all inherit the single version in [`version.nix`](./version.nix).
There are no per-module versions.

| Bump        | When                                                                 |
| ----------- | -------------------------------------------------------------------- |
| **MAJOR**   | Breaking: option/host/output removed or renamed incompatibly, data-model or `system.stateVersion` change. Needs a migration note below. |
| **MINOR**   | Backwards-compatible addition: new module, host, option (with a default), or feature. |
| **PATCH**   | Fix, docs, or behaviour-preserving refactor.                         |

Every version also has a **name**: `versionName` in `version.nix`
(e.g. `v1.2.0 kleine-katze`) — a `v<semver>` plus one lowercase
codename word. The codename must change on every MAJOR/MINOR bump;
PATCH bumps may keep it.

**How to release (DAU-proof, two spots in the same commit):**

1. Move/fill the `[Unreleased]` section below into
   `## [<version>] — <codename> — <YYYY-MM-DD>`.
2. Bump `version`, `codename` and `date` in `version.nix` to match.

The `repository` check (`nix build .#checks.x86_64-linux.repository`)
fails if `CHANGELOG.md` has no heading for the version in
`version.nix`, so a forgotten changelog entry cannot slip through.
Write entries for end users of the config (what changed on the
machines), grouped under Added / Changed / Deprecated / Removed /
Fixed / Security. Empty sections are deleted, not left behind.

## [Unreleased]

<!-- New changes go here, newest first. -->

### Changed

- Plain-Nix/DAU cleanup pilot for `ntfy`, `attic`, `rustdesk`,
  `apt-cache` and `paperless` modules: `enable` now via
  `lib.mkEnableOption` (with description), descriptions on all
  options, `ntfy.port`/`attic.port` (default 80) drive both the
  listen address and the firewall instead of duplicated literals,
  and `rustdesk.relayHost` (default `10.8.0.25`) replaces the
  hardcoded relay IP. Defaults unchanged — no host config changes
  needed.
- Same pilot pattern for `registry` and `mopidy`: `mkEnableOption`
  with descriptions, and `mopidy.mpdHost`/`mopidy.mpdPort`
  (defaults `10.8.0.1`/`6600`) replace the duplicated literals in
  the MPD settings and firewall rule.

### Fixed

- `hosts/mireo/authdns-microvm.nix`: `{ ... }:` → `_:` so `statix check`
  (repository check) passes again.
- `modules/nixos/opencode-webui.nix`, `pkgs/opencode-webui/default.nix`,
  `tests/opencode-webui.nix`: `nixfmt` (RFC 166) so the formatting check
  passes again. Pure formatting, no behaviour change.

## [1.0.0] — foundation — 2027-01-01

Baseline release: first versioned snapshot of the whole repository.
Everything that existed before this changelog is inventoried here so
future entries only describe diffs.

### Added

- **Versioning & release process**: `version.nix` as the single
  source of truth (`version`, `codename`, `date`, `versionName`),
  this changelog, `just version`, and a `lucy.version` NixOS module
  that writes the version name to `/etc/lucy-version` on every host.
- **Pull-request rules**: `.github/pull_request_template.md` with the
  mandatory checklist (checks, changelog, RFC 166/119, secrets,
  rollback) and `CONTRIBUTING.md` sections on PR conditions,
  standards/RFCs and releasing.
- **Auto-deploy**: `.woodpecker/deploy.yml` deploys `p53` and `mireo`
  via Cachix Deploy after the full check suite passes on a push to
  `unstable` or `master`; `[skip deploy]` in the commit/merge title
  opts out. Manual emergency deploy stays `cache-deploy.yml`.
- **Hosts**: `p53` (ThinkPad desktop/laptop), `mireo` (server/router
  with 25 microVM definitions: artifacts, authdns, communication,
  cups, dash, devops, dns, documents, fxsync, grafana, lldap, mail,
  musicbox, nanobot, nixarr, ntp, openclaw, pocket-id, radius,
  remote, sshkeys, uptime-kuma, vaultwarden, wiki), `gelbetasse`
  (VPS overlay configs), `nyagate` (remote server, secrets only so
  far), `pxe-desktop` (installer/PXE boot).
- **NixOS modules** (`modules/nixos/`, aggregator in `default.nix`):
  ap515, ap515-webui, apt-cache, asterisk, attic, audio-stream, base,
  cups, deskflow, dns-adguard, dns-authoritative, dwl-scroll,
  epg-refresh, fonts, fritzbox, gaming, home-env, hydra, iventoy,
  lucy-ca, lucy-wildcard, mastodon, matrix, matrix-bridges,
  minecraft, mopidy, netwatch, ntfy, nvidia, nvidia-resume,
  opencode-webui, packages, paperless, plasma, radius-ldap, registry,
  reverse-proxy, rustdesk, serial-getty, sops, sso, sunshine,
  tailscale, topology, tor-relay, tvheadend, uptime-kuma-sync, voip,
  waybar, waydroid, woodpecker.
- **Home modules** (`modules/home/`): dunst, opencode, plasma, ssh,
  stylix, waybar.
- **Packages** (`pkgs/`): ap515-webui, dokuwiki-authgateway,
  dokuwiki-cyberdeck, dokuwiki-translation, dwl-scroll,
  ff-bb-firmware, iventoy, lucy-ca, mastodon-glitch, nanobot,
  opencode-webui, st-wayland, tvheadend, uptime-kuma-api2.
- **Flake outputs**: `nixosConfigurations` (mireo, p53), `apps`
  (check, check-full, check-light, deploy-mireo, deploy-p53,
  ff-bb-build, menu, rebuild, setup-sops, update), `packages`,
  `checks` (incl. the per-topic `builders-*` suite), `deploy` nodes
  (deploy-rs), `topology`, and `lib.version`.
- **CI** (Woodpecker on the mireo devops VM): `check.yml`
  (check-light → eval → check-full on push/PR/manual),
  `cache-deploy.yml` (manual, master), `topology.yml` (push to
  master, commits regenerated SVGs back with `[skip ci]`).
- **Profiles & data model**: `profiles/base.nix` + `desktop.nix`;
  `data/` roles → bundles/presets/module flags for hosts and users.
- **Independent sub-flake**: `nixbsd/` (experimental BSD image,
  isolated inputs/lockfile).

### Changed

- Nothing yet — this is the baseline. Future diffs are recorded per
  release above.

[Unreleased]: https://github.com/flakesonnix/homelab/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/flakesonnix/homelab/releases/tag/v1.0.0
