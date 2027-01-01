{ pkgs, self }:
let
  inherit (pkgs) lib;
  formatting = import ../lib/formatting.nix { inherit pkgs; };
  serviceData = import ../data/services { inherit lib pkgs; };
  storageData = import ../data/storage { inherit lib pkgs; };
  services = import ../lib/services.nix { inherit lib pkgs; };
  network = import ../lib/network.nix { inherit lib pkgs; };
  storage = import ../lib/storage.nix { inherit lib pkgs; };
  docs = import ../lib/docs { inherit lib pkgs; };
  generatedDocs = docs.generate.generate {
    hosts.fixture = {
      description = "Fixture host";
      hardware.info = "Fixture hardware";
    };
  };
  reconciliation = import ../lib/reconciliation.nix { inherit lib pkgs; };
  databases = services.mkPostgresDatabases [
    {
      name = "fixture";
      owner = "fixture";
      port = 5432;
      passwordSecret = "database/fixture";
    }
  ];
  reconciler = reconciliation.mkSafeReconciler {
    name = "fixture";
    script = "true";
  };
  # version.nix is the single source of truth (see CHANGELOG.md).
  repoVersion = import ../version.nix;
  changelog = builtins.readFile ../CHANGELOG.md;
  appNames = [
    "check"
    "check-full"
    "check-light"
    "deploy-mireo"
    "deploy-p53"
    "ff-bb-build"
    "menu"
    "rebuild"
    "setup-sops"
    "update"
  ];
in
assert
  builtins.attrNames self.nixosConfigurations == [
    "mireo"
    "p53"
  ];
assert builtins.attrNames self.apps.${pkgs.stdenv.hostPlatform.system} == appNames;
assert
  builtins.attrNames self.nixosModules == [
    "dwl-scroll"
    "lucy-ca"
    "nixos"
  ];
assert
  builtins.attrNames self.deploy.nodes == [
    "mireo"
    "p53"
  ];
assert self.deploy.nodes.mireo.remoteBuild;
assert self.deploy.nodes.mireo.hostname == "10.8.0.1";
assert self.deploy.nodes.p53.hostname == "localhost";
assert
  builtins.attrNames self.packages.${pkgs.stdenv.hostPlatform.system} == [
    "cachix-deploy"
    "dwl-scroll"
    "ff-bb-overlay"
    "full-ci-checks"
    "lucy-ca"
    "lucy-ca-apt-repo"
    "lucy-ca-deb"
    "lucy-ca-rpm"
    "pxe-desktop-boot"
    "st-wayland"
    "topology"
    "uptime-kuma-api2"
  ];
# Per-topic builder checks: the full-ci bundle is key-derived, so a dropped
# builders-<topic> entry would silently lose CI coverage. Pin the exact set.
assert
  builtins.filter (lib.hasPrefix "builders-") (
    builtins.attrNames self.checks.${pkgs.stdenv.hostPlatform.system}
  ) == [
    "builders-asterisk-fax"
    "builders-ci-check-app"
    "builders-ci-check-bundle"
    "builders-epg"
    "builders-iventoy"
    "builders-keygen"
    "builders-keygen-raw"
    "builders-kuma"
    "builders-kuma-status-page"
    "builders-microvm-host-keys"
    "builders-microvm-secrets-shares"
    "builders-microvm-wait"
    "builders-minecraft"
    "builders-mireo-optional-data"
    "builders-mireo-voice-disabled"
    "builders-mopidy"
    "builders-nom-aliases"
    "builders-ollama"
    "builders-tor-relay"
    "builders-tvheadend"
    "builders-voip"
    "builders-waybar-notifications"
  ];
assert serviceData.serviceNames == builtins.attrNames serviceData.services;
assert (serviceData.getService "postgres").ip == "10.8.0.28";
assert (storageData.getDataDir "fax").path == "/data/fax";
assert builtins.length storageData.tmpfilesRules == builtins.length storageData.dataDirConfigs;
assert lib.all builtins.isString storageData.tmpfilesRules;
assert
  (builtins.head databases).ensureDatabases == [
    {
      name = "fixture";
      owner = "fixture";
      port = 5432;
    }
  ];
assert reconciler.systemd.services.reconcile-fixture.serviceConfig.Restart == "on-failure";
# Versioning: SemVer shape, changelog heading matches version.nix,
# and every host that imports the aggregator carries /etc/lucy-version.
assert builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+" repoVersion.version != null;
assert repoVersion.codename != "";
assert builtins.isString repoVersion.versionName;
assert lib.hasPrefix "v${repoVersion.version} " repoVersion.versionName;
assert lib.hasInfix "## [${repoVersion.version}]" changelog;
assert lib.hasInfix "## [Unreleased]" changelog;
assert lib.hasInfix "[skip deploy]" (builtins.readFile ../.woodpecker/deploy.yml);
assert
  self.nixosConfigurations.p53.config.environment.etc."lucy-version".text
  == "${repoVersion.versionName}\n";
assert
  self.nixosConfigurations.mireo.config.environment.etc."lucy-version".text
  == "${repoVersion.versionName}\n";
assert
  network.mkDNSZone {
    domain = "fixture.test";
    hosts = [ "fixture.test,192.0.2.1" ];
  } == {
    domain = "fixture.test";
    expand-hosts = true;
    local = "/fixture.test/";
    host-record = [ "fixture.test,192.0.2.1" ];
  };
assert
  storage.mkStorageVolume {
    name = "fixture";
    mountPoint = "/data";
    size = 1024;
    user = "fixture";
    group = "fixture";
  } == {
    image = "fixture.img";
    mountPoint = "/data";
    size = 1024;
    user = "fixture";
    group = "fixture";
  };
assert generatedDocs.docs.fixture.id == "fixture";
assert generatedDocs.docs.fixture.description == "Fixture host";
assert generatedDocs.frontend.fixture.hardware.info == "Fixture hardware";
assert
  docs.jsonRender.renderDocument generatedDocs.docs.fixture
  == builtins.removeAttrs generatedDocs.docs.fixture [ "_type" ];
pkgs.runCommand "repository-tooling"
  {
    nativeBuildInputs = [
      pkgs.gitMinimal
      pkgs.nixfmt
      pkgs.nix
      pkgs.shellcheck
      pkgs.statix
      formatting.formatter
    ];
  }
  ''
    # Changelog/version/PR conditions must not rot away silently.
    grep -F '## [${repoVersion.version}]' ${../CHANGELOG.md} >/dev/null \
      || { echo "CHANGELOG.md lacks heading for version ${repoVersion.version} (version.nix) — bump both together" >&2; exit 1; }
    grep -Fq '## [Unreleased]' ${../CHANGELOG.md} \
      || { echo "CHANGELOG.md lacks an [Unreleased] section" >&2; exit 1; }
    grep -Fq 'version.nix' ${../.github/pull_request_template.md} \
      || { echo "PR template lost the version.nix/changelog condition" >&2; exit 1; }
    grep -Fq 'check-light' ${../.github/pull_request_template.md} \
      || { echo "PR template lost the check-light condition" >&2; exit 1; }
    grep -Fq '[skip deploy]' ${../.woodpecker/deploy.yml} \
      || { echo "auto-deploy pipeline lost the [skip deploy] opt-out" >&2; exit 1; }
    grep -Fq 'depends_on: [check-full]' ${../.woodpecker/deploy.yml} \
      || { echo "auto-deploy must depend_on check-full (deploy only when everything passes)" >&2; exit 1; }

    statix check --config ${../statix.toml} ${self}
    shellcheck ${../scripts/format-nix.sh}
    shellcheck ${../scripts/new-host.sh}

    export HOME="$TMPDIR/home"
    mkdir -p "$HOME" fixture/nested fixture/untracked fixture/.sops
    cd fixture
    git init -q
    cp ${../.gitignore} .gitignore
    for path in '#source.nix#' '.#source.nix' 'nested/#source.nix#' 'nested/.#source.nix'; do
      git check-ignore --quiet -- "$path"
    done
    for path in source.nix nested/source.nix; do
      if git check-ignore --quiet -- "$path"; then
        echo "gitignore hides source file: $path" >&2
        exit 1
      fi
    done
    printf '{x=1;}\n' > source.nix
    printf '{y=2;}\n' > 'nested/source with spaces.nix'
    printf 'invalid generated config\n' > nested/hardware-configuration.nix
    printf 'invalid private config\n' > .sops/private.nix
    printf 'invalid untracked config\n' > untracked/build.nix
    printf 'invalid external config\n' > "$TMPDIR/external.nix"
    ln -s "$TMPDIR/external.nix" linked.nix
    git add source.nix nested linked.nix

    if format-nix --check; then
      echo 'formatter check accepted unformatted source' >&2
      exit 1
    fi
    format-nix
    format-nix --check
    grep -Fx '{ x = 1; }' source.nix
    grep -Fx '{ y = 2; }' 'nested/source with spaces.nix'
    grep -Fx 'invalid generated config' nested/hardware-configuration.nix
    grep -Fx 'invalid private config' .sops/private.nix
    grep -Fx 'invalid untracked config' untracked/build.nix
    grep -Fx 'invalid external config' "$TMPDIR/external.nix"

    # Invoking from a subtree must not modify siblings or the repository root.
    printf '{x=3;}\n' > source.nix
    printf '{y=4;}\n' > 'nested/source with spaces.nix'
    (cd nested && format-nix && format-nix --check)
    grep -Fx '{x=3;}' source.nix
    grep -Fx '{ y = 4; }' 'nested/source with spaces.nix'
    if format-nix --unknown; then
      echo 'formatter accepted an unsupported argument' >&2
      exit 1
    fi

    # Scaffolding must survive the official formatter without rewriting the wrong
    # attribute set or allocating a reserved/dynamic address. Work on private copies.
    cd "$TMPDIR"
    mkdir -p scaffolding/hosts/mireo scaffolding/flake
    cd scaffolding
    cp ${../flake.nix} flake.nix
    cp flake.nix original-flake.nix
    cp ${../flake/hosts.nix} flake/hosts.nix
    cp ${../hosts/mireo/default.nix} hosts/mireo/default.nix
    cp ${../hosts/mireo/vm-ips.nix} hosts/mireo/vm-ips.nix
    cp ${../hosts/mireo/ntp-microvm.nix} hosts/mireo/ntp-microvm.nix
    bash ${../scripts/new-host.sh} host fixture-host
    nix-instantiate --parse flake.nix >/dev/null
    nix-instantiate --parse flake/hosts.nix >/dev/null
    nix-instantiate --parse hosts/fixture-host/configuration.nix >/dev/null
    grep -F '"fixture-host" = mkHost' flake/hosts.nix
    grep -F '../hosts/fixture-host/configuration.nix' flake/hosts.nix
    grep -F '../../profiles/base.nix' hosts/fixture-host/configuration.nix
    cmp flake.nix original-flake.nix
    if bash ${../scripts/new-host.sh} host fixture-host; then
      echo 'scaffolding overwrote an existing host' >&2
      exit 1
    fi
    bash ${../scripts/new-host.sh} host 123-host
    nix-instantiate --parse flake/hosts.nix >/dev/null
    # Stub nixosSystem to validate the generated registration and module path
    # without evaluating real machines or fetching any flake inputs.
    nix-instantiate --eval --strict --expr '
      let
        registry = import ./flake/hosts.nix {
          inputs.nixpkgs.lib.nixosSystem = args: args;
        };
        hosts = registry.flake.nixosConfigurations;
      in
        assert hosts.fixture-host.modules == [ ./hosts/fixture-host/configuration.nix ];
        assert hosts."123-host".modules == [ ./hosts/123-host/configuration.nix ];
        true
    ' | grep -Fx true
    cp flake/hosts.nix original-hosts.nix
    sed -i '/# scaffold:host-registrations/d' flake/hosts.nix
    if bash ${../scripts/new-host.sh} host missing-marker; then
      echo 'scaffolding accepted a missing registration marker' >&2
      exit 1
    fi
    test ! -e hosts/missing-marker
    test ! -e data/hosts/missing-marker
    cp original-hosts.nix flake/hosts.nix
    bash ${../scripts/new-host.sh} vm fixture-vm
    grep -F './fixture-vm-microvm.nix' hosts/mireo/default.nix
    grep -F 'ip = "10.8.0.3";' hosts/mireo/fixture-vm-microvm.nix
    nix-instantiate --parse hosts/mireo/default.nix >/dev/null
    bash ${../scripts/new-host.sh} vm another-vm
    grep -F 'ip = "10.8.0.4";' hosts/mireo/another-vm-microvm.nix
    nixfmt --check flake.nix flake/hosts.nix \
      hosts/{fixture-host,123-host}/{configuration,default,host}.nix \
      data/hosts/{fixture-host,123-host}/settings.nix \
      hosts/mireo/default.nix hosts/mireo/*-vm-microvm.nix

    touch "$out"
  ''
