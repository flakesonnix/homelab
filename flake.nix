{
  description = "NixOS dotfiles for lucy";

  nixConfig = {
    accept-flake-config = true;
    extra-substituters = [
      "https://nix-gaming.cachix.org"
      "https://meow.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
      "meow.cachix.org-1:rpU7Nkyd/gfCE/fkEZ10tno08XvdvlnVq2ut3RMoC/g="
    ];
    warn-dirty = false;
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };

    wrappers = {
      url = "github:lassulus/wrappers";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak = {
      url = "github:gmodena/nix-flatpak";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixGaming = {
      url = "github:fufexan/nix-gaming";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative Plasma (KDE) configuration for Home Manager, used by the
    # macOS-inspired Plasma profile (modules/nixos/plasma.nix).
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    run0-sudo-shim = {
      url = "github:lordgrimmauld/run0-sudo-shim";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # *arr media stack (Sonarr/Radarr/Prowlarr/...), imported into the nixarr
    # microVM below. Keep nixarr's own nixpkgs pin: its module is evaluated
    # with mireo's pkgs, but its checks/devShell rely on the locked 25.11.
    nixarr = {
      url = "github:nix-media-server/nixarr";
    };

    nix-topology = {
      url = "github:oddlama/nix-topology";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # EWM (Emacs Wayland Manager) compositor + NixOS module, pinned 2026-10-14.
    # Tarball input: lib.fileset.gitTracked evaluates store paths without
    # filtering, so no git checkout is needed.
    # Deliberately NOT following our nixpkgs (July 2026, libdisplay-info 0.2):
    # EWM pins libdisplay-info 0.3, which only its own locked nixpkgs provides.
    ewm = {
      url = "https://codeberg.org/ezemtsov/ewm/archive/a26d17f885f86b3e3adde7315c9720283820286f.tar.gz";
    };
  };

  # Custom flake outputs (intentional, used by external tools):
  # - deploy (deploy-rs): flake.deploy.nodes for `deploy .#<host>`
  # - topology (nix-topology): flake.topology for `nix build .#topology`
  # Warnings about "unknown flake output" for these are expected and can be ignored;
  # they are not standard outputs like `packages` or `checks` but are required by
  # their respective tools. See docs/data-model.tex.
  outputs = inputs: inputs.flake-parts.lib.mkFlake { inherit inputs; } ./flake;
}
