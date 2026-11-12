{ pkgs, self }:
let
  inherit (pkgs) lib;
  formatting = import ../lib/formatting.nix { inherit pkgs; };
  fleet = import ../nixfleet { inherit pkgs; };
  serviceData = import ../data/services { inherit lib pkgs; };
  storageData = import ../data/storage { inherit lib pkgs; };
  services = import ../lib/services.nix { inherit lib pkgs; };
  network = import ../lib/network.nix { inherit lib pkgs; };
  storage = import ../lib/storage.nix { inherit lib pkgs; };
  identity = import ../lib/identity.nix { inherit lib pkgs; };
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
  appNames = [
    "check"
    "check-full"
    "check-light"
    "deploy-mireo"
    "deploy-p53"
    "docs-pdf"
    "menu"
    "nixfleet"
    "nixfleet-manifest"
    "rebuild"
    "setup-sops"
    "update"
    "wiki-pdf"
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
    "home"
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
    "dwl-scroll"
    "full-ci-checks"
    "lucy-ca"
    "nixfleet"
    "nixfleet-agent"
    "nixfleet-api"
    "nixfleet-manifest"
    "nixfleet-ui"
    "nixfleet-web"
    "pxe-desktop-boot"
    "st-wayland"
    "topology"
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
assert
  identity.mkKeycloakRealm {
    realmName = "fixture";
    clients = [ "fixture-client" ];
    groups = [ "fixture-group" ];
    roles = [ "fixture-role" ];
  } == {
    realm = "fixture";
    enabled = true;
    sslRequired = "external";
    clients = [ "fixture-client" ];
    groups = [ "fixture-group" ];
    roles = [ "fixture-role" ];
  };
assert generatedDocs.docs.fixture.id == "fixture";
assert generatedDocs.docs.fixture.description == "Fixture host";
assert generatedDocs.frontend.fixture.hardware.info == "Fixture hardware";
assert
  docs.jsonRender.renderDocument generatedDocs.docs.fixture
  == builtins.removeAttrs generatedDocs.docs.fixture [ "_type" ];
assert lib.all (p: p.tests.unit.drvPath == fleet.tests.drvPath) [
  fleet.api
  fleet.agent
  fleet.cli
];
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
    statix check --config ${../statix.toml} ${self}
    shellcheck ${../scripts/format-nix.sh}
    shellcheck ${../scripts/new-host.sh}

    # Go packages only carry Go source, not unrelated frontend/docs/artifacts.
    test -e ${fleet.api.src}/go.mod
    test -e ${fleet.api.src}/api/main.go
    test ! -e ${fleet.api.src}/docs
    test ! -e ${fleet.api.src}/artifacts
    test ! -e ${fleet.api.src}/web
    test ! -e ${fleet.api.src}/default.nix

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
    grep -F 'ip = "10.8.0.8";' hosts/mireo/fixture-vm-microvm.nix
    nix-instantiate --parse hosts/mireo/default.nix >/dev/null
    bash ${../scripts/new-host.sh} vm another-vm
    grep -F 'ip = "10.8.0.33";' hosts/mireo/another-vm-microvm.nix
    nixfmt --check flake.nix flake/hosts.nix \
      hosts/{fixture-host,123-host}/{configuration,default,host}.nix \
      data/hosts/{fixture-host,123-host}/settings.nix \
      hosts/mireo/default.nix hosts/mireo/*-vm-microvm.nix

    touch "$out"
  ''
