# 🐾 NixOS Homelab

My NixOS setup (2026).

It started as some dotfiles and somehow turned into a small framework for managing my machines. At this point I'm mostly trying to keep it from becoming worse.

## What's in here?

* ❄️ NixOS + Home Manager
* 🖥️ `p53` — my ThinkPad P53 desktop/laptop
* 🏠 `mireo` — my home server/router with 17 configured microVMs; nine more specs are disabled
* 📦 roles, bundles and presets for composing hosts
* 🔐 sops-nix / age for secrets
* 🌐 networking, NFS, PXE, microVMs (via microvm.nix)

The framework stuff lives mostly under `lib/` and `data/`.

## Hosts

### p53

The `p53` configuration targets a ThinkPad P53 with an i7-9750H, Intel UHD 630 and a Quadro T1000. PRIME offload keeps the verified NVIDIA 580 driver.

SDDM defaults to KDE Plasma 6 with the macOS-inspired profile (`lucy.plasma.macos`, see `docs/modules.tex`); [dwl-scroll](docs/dwl-scroll.tex) stays installed and selectable in the session menu. Fingerprint login, Iosevka fonts, gaming and Sunshine streaming remain.

### mireo

My little home server/router.

It handles DHCP/DNS, IPv4 NAT, IPv6 via the FritzBox, NFS, Pixiecore/netboot.xyz PXE and a bunch of services and microVMs. `/data` is optional at boot, so a missing data disk does not take down the router. Firefox Sync uses LAN-only HTTPS; the shared `lucy-ca` package/module distributes its public trust anchor. A CA-signed wildcard cert for `home.arpa`/`*.home.arpa` is deployed via `lucy-wildcard`; Ubuntu/Fedora clients can install the same root with `nix build .#lucy-ca-deb` / `.#lucy-ca-rpm`.

## Common commands

Run from the repository root. Rebuild and deploy commands activate configurations; checks do not.

Pushing to `master` does not activate Cachix Deploy. To deploy both hosts through GitHub Actions, manually run **CI** on `master` with **Activate Cachix Deploy for p53 and mireo** enabled. Activation requires the CI checks in that run to pass.

```sh
nix develop                 # tools, including just, nixfmt and statix
just check-light            # evaluate formatter/devShell/app outputs
just check-full             # build the aggregate CI checks
just rebuild                # switch the local p53 configuration via nh
just deploy-mireo           # deploy-rs over SSH; builds on mireo
just pxe-boot               # build optional custom Xfce installer, not default PXE
```

## Documentation

Documentation lives in two LaTeX books, built as PDFs with `just docs-pdf` / `just wiki-pdf` (pdfLaTeX via latexmk):

* [Hosts, networking and Firefox Sync enrollment](docs/hosts.tex)
* [NixOS and Home Manager modules](docs/modules.tex)
* [dwl-scroll configuration, shortcuts and verification](docs/dwl-scroll.tex)
* [Roles, bundles, presets and package registries](docs/data-model.tex)
* [Secrets](docs/secrets.tex), [printing](docs/printing.tex), [gaming](docs/gaming-p53.tex) and [NFS clients](docs/nfs-ubuntu-client.tex)
* [Wiki book](wiki/main.tex) — conceptual chapters and operational summaries
* [Experimental NixBSD bootstrap](nixbsd/README.md) — isolated subflake, not a Linux deploy target
* [Contributing and repository conventions](CONTRIBUTING.md) — layout, RFC-based formatting and checks

## Structure

```text
flake.nix                   # inputs + flake-parts entry point
flake/                      # hosts, packages, checks, apps, deploy, topology

data/
├── hosts/
├── roles/
├── bundles/
├── presets/
└── packages/

lib/
└── framework/

modules/
├── nixos/
└── home/

hosts/
├── p53/
├── mireo/
└── pxe-desktop/             # optional installer package

home/
└── lucy/

pkgs/                       # dwl-scroll, lucy-ca
docs/                       # detailed guides (LaTeX book)
wiki/                       # conceptual wiki (LaTeX book)
nixbsd/                     # independent experimental flake
```

Each machine's `hosts/<name>/configuration.nix` selects its complete module stack.
The idea is that hosts mostly describe **what they are**, rather than containing a giant pile of unrelated NixOS options.

## Why?

Because apparently `configuration.nix` wasn't complicated enough.

And because I wanted to see how far I could push Nix before deciding I should probably have written a compiler instead.

## Status

This is **my actual homelab** (started March 2026, actively developed).

Things will change.
Some parts are over-engineered.
Some parts are probably bad ideas (still TBD).

If something looks weird, there's a good chance there's a reason — or I just haven't fixed it yet.

🐾
