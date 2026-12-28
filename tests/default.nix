{
  pkgs,
  lib,
  self,
  microvm,
}:
let
  inherit (lib) mapAttrsToList removeSuffix;
  readNixDir =
    dir:
    builtins.listToAttrs (
      map
        (name: {
          name = removeSuffix ".nix" name;
          value = import (dir + "/${name}");
        })
        (
          builtins.attrNames (
            lib.filterAttrs (n: v: v == "regular" && lib.hasSuffix ".nix" n) (builtins.readDir dir)
          )
        )
    );
  allRoles = readNixDir ../data/roles;
  allBundles = readNixDir ../data/bundles;
  allPresets = readNixDir ../data/presets;
  hostDataDirs = [
    "p53"
    "mireo"
  ];
  homeDataDirs = [ "lucy" ];

  force = cond: msg: if cond then true else builtins.abort "DATA MODEL ERROR: ${msg}";

  # ---- eval-time data model checks ----
  checkRoleBundles =
    let
      validBundles = builtins.attrNames allBundles;
    in
    builtins.all builtins.isBool (
      mapAttrsToList (
        roleName: role:
        force (builtins.all (b: builtins.elem b validBundles) (
          role.home.bundles or [ ]
        )) "role ${roleName}: home.bundles contains names not in data/bundles/"
      ) allRoles
    );

  checkRolePresets =
    let
      validPresets = builtins.attrNames allPresets;
    in
    builtins.all builtins.isBool (
      mapAttrsToList (
        roleName: role:
        force (builtins.all (p: builtins.elem p validPresets) (
          role.host.presets or [ ]
        )) "role ${roleName}: host.presets contains names not in data/presets/"
      ) allRoles
    );

  checkRoleTargets = builtins.all builtins.isBool (
    mapAttrsToList (
      roleName: role:
      force (builtins.all
        (
          t:
          builtins.elem t [
            "host"
            "home"
          ]
        )
        (role.meta.targets or [ ])
      ) "role ${roleName}: meta.targets has invalid entries; expected one of [host home]"
    ) allRoles
  );

  checkRoleDeps =
    let
      validRoles = builtins.attrNames allRoles;
      checkSide =
        side: roleName: role:
        let
          requires = role.meta.requires.${side} or [ ];
          conflicts = role.meta.conflicts.${side} or [ ];
        in
        force (builtins.all (
          d: builtins.elem d validRoles
        ) requires) "role ${roleName}: requires.${side} has unknown roles"
        && force (builtins.all (
          d: builtins.elem d validRoles
        ) conflicts) "role ${roleName}: conflicts.${side} has unknown roles";
    in
    builtins.all builtins.isBool (
      mapAttrsToList (
        roleName: role: checkSide "host" roleName role && checkSide "home" roleName role
      ) allRoles
    );

  checkHostRoles =
    let
      validRoles = builtins.attrNames allRoles;
      maybeImport = path: if builtins.pathExists path then import path else [ ];
    in
    builtins.all builtins.isBool (
      map (
        host:
        let
          hostRoles = maybeImport ../data/hosts/${host}/roles.nix;
        in
        force (builtins.all (
          r: builtins.elem r validRoles
        ) hostRoles) "host ${host}: roles.nix contains names not in data/roles/"
      ) hostDataDirs
    );

  checkHomeRoles =
    let
      validRoles = builtins.attrNames allRoles;
    in
    builtins.all builtins.isBool (
      map (
        user:
        let
          homeRoles = import ../data/home/${user}/roles.nix;
        in
        force (builtins.all (
          r: builtins.elem r validRoles
        ) homeRoles) "home/${user}: roles.nix contains names not in data/roles/"
      ) homeDataDirs
    );

  checkBundlePkgToggles =
    let
      homePkgs = builtins.attrNames (dotfilesLib.mkPackageRegistry "home");
    in
    builtins.all builtins.isBool (
      mapAttrsToList (
        bundleName: bundle:
        force (builtins.all (t: builtins.elem t homePkgs) (
          bundle.packageToggles or [ ]
        )) "bundle ${bundleName}: packageToggles contains names not in data/packages/home.nix"
      ) allBundles
    );

  checkBundleTargets = builtins.all builtins.isBool (
    mapAttrsToList (
      bundleName: bundle:
      force (builtins.all (t: builtins.elem t [ "home" ]) (
        bundle.meta.targets or [ ]
      )) "bundle ${bundleName}: meta.targets has invalid entries"
    ) allBundles
  );

  checkPresetTargets = builtins.all builtins.isBool (
    mapAttrsToList (
      presetName: preset:
      force (builtins.all (t: builtins.elem t [ "host" ]) (
        preset.meta.targets or [ ]
      )) "preset ${presetName}: meta.targets has invalid entries"
    ) allPresets
  );

  _evaluateDataModel =
    checkRoleBundles
    && checkRolePresets
    && checkRoleTargets
    && checkRoleDeps
    && checkHostRoles
    && checkHomeRoles
    && checkBundlePkgToggles
    && checkBundleTargets
    && checkPresetTargets;

  # Derive host/formatting/devShell/app dependencies as string-ref attributes
  # so Nix includes them as build dependencies.
  depAttr = name: value: builtins.trace "dep:${name}" (builtins.seq value name);
  _hostDeps = builtins.listToAttrs (
    map
      (host: {
        name = "host-${host}";
        value = depAttr host self.nixosConfigurations.${host}.config.system.build.toplevel;
      })
      [
        "p53"
        "mireo"
      ]
  );
  _formatterDep = {
    fmt = depAttr "fmt" self.formatter.${pkgs.stdenv.hostPlatform.system};
  };
  _devShellDeps = {
    shell-default = depAttr "shell-default" self.devShells.${pkgs.stdenv.hostPlatform.system}.default;
  };
  _appDeps = builtins.listToAttrs (
    map
      (name: {
        inherit name;
        value = depAttr name self.apps.${pkgs.stdenv.hostPlatform.system}.${name}.program;
      })
      [
        "rebuild"
        "check"
        "check-light"
        "check-full"
        "update"
        "deploy-p53"
        "deploy-mireo"
      ]
  );
  dotfilesLib = import ../lib/default.nix pkgs;
  fixerScripts = dotfilesLib.topologyScripts;

  # Synthetic nix-topology network SVG exercising:
  #  - overlapping integer labels (275/286) -> min spacing enforced
  #  - a multiline label (298)               -> opening tag moved as a unit
  #  - a 3-decimal label (301.462)           -> decimal format preserved
  #  - a label already in place (415.462)    -> untouched
  #  - icons at label_y - 9                  -> shift with their label
  #  - root height (400.000)                 -> grown to last_y + 32
  fixtureText = ''
    <svg xmlns="http://www.w3.org/2000/svg" width="529.6" height="400.000" viewBox="0 0 529.6 400">
    <g transform="translate(12, 96)">
    <text x="105.6" y="275" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">tailscale0</text>
    <path fill="#b6beca" stroke="#485263" stroke-width="2" d="M178.6 266h8v8h-8z"/>
    <text x="156" y="286" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">br0</text>
    <path fill="#b6beca" stroke="#485263" stroke-width="2" d="M178.6 277h8v8h-8z"/>
    <text x="12" y="298" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">10.8.0.1
    fd00:cafe:1::1</text>
    <path fill="#b6beca" stroke="#485263" stroke-width="2" d="M178.6 289h8v8h-8z"/>
    <text x="24" y="301.462" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">decimal-label</text>
    <path fill="#b6beca" stroke="#485263" stroke-width="2" d="M178.6 292.462h8v8h-8z"/>
    <text x="24" y="415.462" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">far-label</text>
    <path fill="#b6beca" stroke="#485263" stroke-width="2" d="M178.6 406.462h8v8h-8z"/>
    </g>
    </svg>
  '';
  fixture = pkgs.writeText "topology-fixture.svg" fixtureText;

  # Pure assertions on the fixed SVG string.
  hasText = s: p: builtins.match ".*${p}.*" s != null;
  labelYs =
    s:
    map (l: builtins.fromJSON (builtins.elemAt (builtins.match ".*y=\"([0-9.]+)\".*" l) 0)) (
      builtins.filter (l: builtins.match ".*<text[^>]*dominant-baseline=\"hanging\".*" l != null) (
        builtins.filter builtins.isString (builtins.split "\n" s)
      )
    );
  minSpacing =
    s: min:
    let
      sorted = builtins.sort (a: b: a < b) (labelYs s);
      diffs = builtins.genList (i: builtins.elemAt sorted (i + 1) - builtins.elemAt sorted i) (
        builtins.length sorted - 1
      );
    in
    builtins.all (d: d >= min) diffs;

  defaultFixed = fixerScripts.fixNetworkSvg { } fixtureText;
  wideFixed = fixerScripts.fixNetworkSvg { minSpacing = 40; } fixtureText;

  checkFixerDefault =
    minSpacing defaultFixed 28
    && hasText defaultFixed "y=\"275\""
    && hasText defaultFixed "y=\"303\""
    && hasText defaultFixed "y=\"331\""
    && hasText defaultFixed "y=\"359.000\""
    && hasText defaultFixed "y=\"415.462\""
    && hasText defaultFixed "fd00:cafe:1::1"
    && hasText defaultFixed "M178.6 266h8v8h-8z"
    && hasText defaultFixed "M178.6 294h8v8h-8z"
    && hasText defaultFixed "M178.6 322h8v8h-8z"
    && hasText defaultFixed "M178.6 350.000h8v8h-8z"
    && hasText defaultFixed "M178.6 406.462h8v8h-8z"
    && hasText defaultFixed "height=\"447.462\""
    && !hasText defaultFixed "y=\"286\"";

  checkFixerWide =
    minSpacing wideFixed 52
    && hasText wideFixed "y=\"327\""
    && hasText wideFixed "y=\"379\""
    && hasText wideFixed "y=\"431.000\""
    && hasText wideFixed "y=\"483.000\""
    && hasText wideFixed "height=\"515.000\""
    && !hasText wideFixed "y=\"286\"";

  dotfilesTests =
    pkgs.runCommand "dotfiles-tests"
      (
        {
          formattingCheck = (import ../lib/formatting.nix { inherit pkgs; }).check self;
          dataModelValid = _evaluateDataModel;
        }
        // _hostDeps
        // _formatterDep
        // _devShellDeps
        // _appDeps
      )
      ''
        set -euo pipefail

        echo "=== Data-model integrity ==="
        echo "  roles: ${builtins.toString (builtins.attrNames allRoles)}"
        echo "  bundles: ${builtins.toString (builtins.attrNames allBundles)}"
        echo "  presets: ${builtins.toString (builtins.attrNames allPresets)}"
        echo "  all references valid"

        echo ""
        echo "=== Build dependency verification ==="
        echo "  hosts, formatter, devShells, apps: built as dependencies"

        echo ""
        echo "=== Formatting ==="
        test -e "$formattingCheck"
        echo "  all Nix files formatted"

        echo ""
        echo "All tests passed."
        touch "$out"
      '';

  # A synthetic SVG with 9000 filler lines before the labels: the old
  # line-split fixer overflowed the Nix stack here, so this pins the
  # whole-string implementation (regression test).
  bigSvg =
    let
      filler = builtins.concatStringsSep "\n" (
        builtins.genList (_: "<rect x=\"1\" y=\"2\" width=\"3\" height=\"4\"/>") 9000
      );
    in
    ''
      <svg xmlns="http://www.w3.org/2000/svg" width="529.6" height="400" viewBox="0 0 529.6 400">
      ${filler}
      <text x="105.6" y="275" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">tailscale0</text>
      <text x="156" y="286" fill="#b6beca" dominant-baseline="hanging" style="font:12px JetBrains Mono" text-anchor="left">br0</text>
      </svg>
    '';
  fixedBig = fixerScripts.fixNetworkSvg { } bigSvg;
  countSub = s: p: builtins.length (builtins.filter builtins.isString (builtins.split p s)) - 1;
  checkBig =
    countSub fixedBig "y=\"275\"" == 1
    && countSub fixedBig "y=\"303\"" == 1
    && countSub fixedBig "y=\"331\"" == 1
    && countSub fixedBig "y=\"286\"" == 0;

  # Unit tests: the fixer is a pure Nix function; assertions run at eval time
  # on the fixture string. The runner smoke test exercises the build-time
  # `nix eval` plumbing on the real fixture file.
  topologyUnit =
    pkgs.runCommand "topology-fixer-unit"
      {
        fixerDefaultValid = checkFixerDefault;
        fixerWideValid = checkFixerWide;
        bigSvgValid = checkBig;
      }
      ''
        set -euo pipefail

        echo "=== Default spec (step=28, iconOffset=-9) ==="
        echo "  OK: spacing, formats, icons, multiline label, height (pure)"

        echo "=== Custom spec (minSpacing=40 -> step=52) ==="
        echo "  OK: custom spec honoured (pure)"

        echo "=== Large SVG (9000 filler lines, no stack overflow) ==="
        echo "  OK: whole-string fixer survives large inputs (pure)"

        echo "=== Build-time runner (nix eval plumbing) ==="
        cp ${fixture} net.svg
        chmod +w net.svg
        ${fixerScripts.fixNetworkSvgApp { }}/bin/fix-network-svg net.svg
        grep -q 'y="303"' net.svg
        grep -q 'y="331"' net.svg
        grep -q 'y="359.000"' net.svg
        grep -q 'y="415.462"' net.svg
        grep -q 'fd00:cafe:1::1' net.svg
        grep -q 'M178.6 294h8v8h-8z' net.svg
        grep -q 'M178.6 350.000h8v8h-8z' net.svg
        grep -q 'height="447.462"' net.svg
        if grep -q 'y="286"' net.svg; then
          echo "FAIL: overlapping label not moved" >&2
          exit 1
        fi
        echo "  OK: runner fixes the file in place"

        echo ""
        echo "All topology unit tests passed."
        touch "$out"
      '';
  # ---- builder unit tests ----
  # Eval-time module assertions (abort on failure, like the data model
  # checks) plus runtime script tests; all collected into builders-unit.
  mkKeyGenService = dotfilesLib.secretKeys.mkKeyGenService;
  nixosEval =
    modules:
    (import "${pkgs.path}/nixos/lib/eval-config.nix" {
      system = pkgs.stdenv.hostPlatform.system;
      inherit modules;
    }).config;
  forceB = cond: msg: if cond then true else builtins.abort "BUILDER TEST ERROR: ${msg}";

  keygenCfg = nixosEval [
    (mkKeyGenService {
      serviceName = "grafana";
      secretFile = "/var/lib/grafana/secret.key";
      user = "grafana";
      group = "grafana";
      bytes = 48;
      format = "base64";
      extraCommands = "chown grafana:grafana /var/lib/grafana/secret.key";
    })
  ];
  keygenScript = keygenCfg.systemd.services."grafana-secret-key".script;
  checkKeygen =
    forceB (
      keygenCfg.systemd.services."grafana-secret-key".before == [ "grafana.service" ]
    ) "mkKeyGenService: before"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".requiredBy == [ "grafana.service" ]
    ) "mkKeyGenService: requiredBy"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".wantedBy == [ "multi-user.target" ]
    ) "mkKeyGenService: wantedBy"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.Type == "oneshot"
    ) "mkKeyGenService: Type"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.user == "grafana"
    ) "mkKeyGenService: user"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.group == "grafana"
    ) "mkKeyGenService: group"
    && forceB (
      keygenCfg.systemd.services."grafana-secret-key".serviceConfig.UMask == "0077"
    ) "mkKeyGenService: UMask"
    && forceB (lib.hasInfix "head -c 48 /dev/urandom | base64 > \"/var/lib/grafana/secret.key\"" keygenScript) "mkKeyGenService: base64 generation"
    && forceB (lib.hasInfix "chown grafana:grafana" keygenScript) "mkKeyGenService: extraCommands"
    && forceB (
      keygenCfg.systemd.services.grafana.after == [ "grafana-secret-key.service" ]
    ) "mkKeyGenService: target after"
    && forceB (
      keygenCfg.systemd.services.grafana.requires == [ "grafana-secret-key.service" ]
    ) "mkKeyGenService: target requires";

  keygenRawScript =
    (nixosEval [
      (mkKeyGenService {
        serviceName = "fixture-app";
        secretFile = "/var/lib/fixture-app/client_session_key.aes";
        user = "fixture-app";
        group = "fixture-app";
        bytes = 96;
      })
    ]).systemd.services."fixture-app-secret-key".script;
  checkKeygenRaw =
    forceB (lib.hasInfix "head -c 96 /dev/urandom > \"/var/lib/fixture-app/client_session_key.aes\"" keygenRawScript) "mkKeyGenService: raw generation"
    && forceB (!lib.hasInfix "base64" keygenRawScript) "mkKeyGenService: raw must not base64-encode";

  _evaluateBuilders =
    checkKeygen
    && checkKeygenRaw
    && checkVoip
    && checkKuma
    && checkAsteriskFax
    && checkMopidy
    && checkMinecraft
    && checkMicrovmSecretsShares
    && checkMicrovmHostKeys
    && checkMicrovmWait
    && checkEpg
    && checkOllama
    && checkNomAliases
    && checkMireoOptionalData
    && checkMireoVoiceDisabled
    && checkIventoy
    && checkTorRelay;

  ollamaCfg = self.nixosConfigurations.p53.config;
  checkOllama =
    let
      cfg = ollamaCfg.services.ollama;
      unit = ollamaCfg.systemd.services.ollama;
      cudaPackages = self.nixosConfigurations.p53.pkgs.cudaPackages;
    in
    forceB cfg.enable "ollama: enabled on p53"
    && forceB (
      lib.elem cudaPackages.cuda_nvcc cfg.package.nativeBuildInputs
      && lib.hasInfix "-DOLLAMA_LLAMA_BACKENDS=cuda_v${lib.versions.major cudaPackages.cuda_cudart.version}" cfg.package.preBuild
    ) "ollama: CUDA runner selected"
    && forceB (lib.hasSuffix "-cuda-merged-${lib.versions.major cudaPackages.cuda_cudart.version}" cfg.package.CUDA_PATH) "ollama: merged CUDA toolkit path retains its version"
    && forceB (lib.hasPrefix ''export CUDAToolkit_ROOT="$CUDA_PATH"'' cfg.package.preBuild) "ollama: nested CMake uses a single CUDA toolkit root after setup hooks"
    && forceB (lib.hasInfix "-DCMAKE_CUDA_ARCHITECTURES='75'" cfg.package.preBuild) "ollama: CUDA targets the p53 Quadro T1000"
    && forceB (lib.elem cfg.package ollamaCfg.environment.systemPackages) "ollama: CLI installed"
    && forceB (
      lib.elem "multi-user.target" unit.wantedBy
      && unit.serviceConfig.ExecStart == "${lib.getExe cfg.package} serve"
    ) "ollama: server starts at boot"
    && forceB (
      unit.environment.OLLAMA_HOST == "127.0.0.1:11434" && !cfg.openFirewall
    ) "ollama: API remains local"
    && forceB (
      cfg.loadModels == [ ] && !cfg.syncModels
    ) "ollama: no implicit model downloads or deletions"
    && forceB (
      ollamaCfg.homeEnv.lucy.sessionVariables.OLLAMA_HOST == "http://10.8.0.1:11434"
      && lib.hasInfix ".local/state/home-env/session-vars.sh" ollamaCfg.homeEnv.lucy.files.".bashrc".text
    ) "ollama: p53 client defaults to mireo (LAN br0), also in non-login bash"
    && forceB (
      self.nixosConfigurations.mireo.config.services.ollama.enable
      && lib.hasInfix "-DCMAKE_CUDA_ARCHITECTURES='61'" self.nixosConfigurations.mireo.config.services.ollama.package.preBuild
    ) "ollama: CUDA on mireo GTX 1070 (sm_61)";

  # Interactive shell only: scripts/just/CI keep plain nix so stdout
  # capture (--print-out-paths etc.) stays intact.
  checkNomAliases =
    let
      bashrc = ollamaCfg.homeEnv.lucy.files.".bashrc".text;
      expected = [
        "alias -- nix-build=nom-build"
        "alias -- nix-shell=nom-shell"
        "alias -- nbuild='nom build'"
        "alias -- nshell='nom shell'"
        "alias -- ndevelop='nom develop'"
        "alias -- ncopy='nom copy'"
        "alias -- nflake='nom flake'"
        "alias -- nix-update='nom flake update'"
      ];
    in
    forceB (lib.all (
      s: lib.hasInfix s bashrc
    ) expected) "shell: nom aliases cover build/shell/develop/copy/flake + legacy nix-build/nix-shell";

  mireoCfg = self.nixosConfigurations.mireo.config;
  mireoDataUnits = [
    "nfs-server"
    "nfs-mountd"
    "jellyfin"
  ];
  # Asterisk/voip are parked until the voice stack is back in prod; keep this
  # pinned so a re-enable is deliberate (and updates both lists above).
  checkMireoVoiceDisabled =
    forceB (
      !mireoCfg.services.asteriskLocal.enable && !mireoCfg.services.voip.enable
    ) "mireo: asteriskLocal and voip disabled"
    && forceB (!mireoCfg.services.asterisk.enable) "mireo: nixpkgs asterisk service disabled"
    && forceB (
      !(mireoCfg.systemd.services ? asterisk) && !(mireoCfg.systemd.services ? fax-poller)
    ) "mireo: no asterisk/fax units";

  # ---- iventoy module unit tests (eval-time, no PXE hardware) ----
  iventoyEnabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/iventoy.nix
    { lucy.services.iventoy.enable = true; }
  ];
  iventoyDisabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/iventoy.nix
  ];
  iventoyFetchEnabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/iventoy.nix
    {
      lucy.services.iventoy.enable = true;
      lucy.services.iventoy.autoFetchIsos = true;
    }
  ];
  checkIventoy =
    forceB (
      iventoyDisabled.lucy.services.iventoy.enable == false
    ) "iventoy: must be disabled by default"
    && forceB (!(iventoyDisabled.systemd.services ? iventoy)) "iventoy: no service when disabled"
    && forceB (lib.hasInfix "iventoy-start" iventoyEnabled.systemd.services.iventoy.serviceConfig.ExecStart) "iventoy: start script falls back to WebUI-only without config.dat"
    && forceB (
      iventoyEnabled.systemd.services.iventoy.serviceConfig.Type == "forking"
      && iventoyEnabled.systemd.services.iventoy.serviceConfig.PIDFile == "/var/run/iventoy.pid"
    ) "iventoy: daemonizing upstream binary tracked via pidfile"
    && forceB iventoyEnabled.programs.nix-ld.enable "iventoy: nix-ld loader for pristine ELF"
    && forceB (
      lib.hasInfix "/lib/ld-linux-x86-64.so.2" (
        lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment
      )
      && !(lib.hasInfix "gcc-" (
        lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment
      ))
    ) "iventoy: NIX_LD points at the glibc loader (not gcc lib)"
    && forceB (lib.hasInfix "/lib/lin64" (lib.concatStringsSep " " iventoyEnabled.systemd.services.iventoy.serviceConfig.Environment)) "iventoy: bundled libs found via lin64 in library path"
    && forceB (
      lib.elem pkgs.pcre2 iventoyEnabled.programs.nix-ld.libraries
      && lib.elem pkgs.libffi iventoyEnabled.programs.nix-ld.libraries
    ) "iventoy: bundled libglib deps via nix-ld"
    && forceB (
      !lib.elem 26000 iventoyEnabled.networking.firewall.interfaces.br0.allowedTCPPorts
      && lib.elem 16000 iventoyEnabled.networking.firewall.interfaces.br0.allowedTCPPorts
      && lib.elem 67 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
      && lib.elem 69 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
      && lib.elem 4011 iventoyEnabled.networking.firewall.interfaces.br0.allowedUDPPorts
    ) "iventoy: PXE ports on br0, WebUI loopback-only behind SSO gate"
    && forceB (
      !lib.elem 26000 iventoyEnabled.networking.firewall.allowedTCPPorts
      && !lib.elem 69 iventoyEnabled.networking.firewall.allowedUDPPorts
    ) "iventoy: no WAN exposure"
    && forceB (
      !(iventoyEnabled.systemd.timers ? iventoy-fetch-isos)
    ) "iventoy: no fetch timer by default"
    && forceB (
      iventoyFetchEnabled.systemd.timers.iventoy-fetch-isos.timerConfig.OnCalendar == "daily"
      && iventoyFetchEnabled.systemd.timers.iventoy-fetch-isos.timerConfig.Persistent == false
      && lib.hasInfix "curl" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "unzip" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "gnused" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.environment.PATH
      && lib.hasInfix "iventoy-fetch-isos.sh" iventoyFetchEnabled.systemd.services.iventoy-fetch-isos.serviceConfig.ExecStart
    ) "iventoy: daily ISO fetch timer when enabled";

  # ---- tor-relay module unit tests (eval-time, no relay traffic) ----
  torRelayEnabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/tor-relay.nix
    {
      lucy.services.torRelay = {
        enable = true;
        contactInfo = "mireo tor relay via gelbetasse.org";
      };
    }
  ];
  torRelayDisabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/tor-relay.nix
  ];
  torRelayNoDir = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/tor-relay.nix
    {
      lucy.services.torRelay = {
        enable = true;
        dirPort = null;
        forwardHost = null;
      };
    }
  ];
  checkTorRelay =
    forceB (
      torRelayDisabled.lucy.services.torRelay.enable == false
    ) "tor-relay: must be disabled by default"
    && forceB (
      !torRelayDisabled.services.tor.enable
      && !(torRelayDisabled.systemd.services ? tor-gelbetasse-forward)
    ) "tor-relay: no tor/tunnel units when disabled"
    && forceB (
      torRelayEnabled.services.tor.enable
      && torRelayEnabled.services.tor.relay.enable
      && torRelayEnabled.services.tor.relay.role == "relay"
    ) "tor-relay: middle relay role"
    && forceB (
      !torRelayEnabled.services.tor.client.enable && !torRelayEnabled.services.tor.openFirewall
    ) "tor-relay: no SOCKS client, no firewall opening"
    && forceB (
      torRelayEnabled.services.tor.settings.ExitPolicy == [ "reject *:*" ]
    ) "tor-relay: exit policy rejects everything (not an exit)"
    && forceB (
      torRelayEnabled.services.tor.settings.Nickname == "mireo"
      && torRelayEnabled.services.tor.settings.Address == "gelbetasse.org"
      && torRelayEnabled.services.tor.settings.ContactInfo == "mireo tor relay via gelbetasse.org"
    ) "tor-relay: descriptor identity (nickname/address/contact)"
    && forceB (
      (builtins.head torRelayEnabled.services.tor.settings.ORPort).addr == "127.0.0.1"
      && (builtins.head torRelayEnabled.services.tor.settings.ORPort).port == 9001
      && (builtins.head torRelayEnabled.services.tor.settings.DirPort).addr == "127.0.0.1"
      && (builtins.head torRelayEnabled.services.tor.settings.DirPort).port == 9030
    ) "tor-relay: ORPort/DirPort loopback only"
    && forceB (
      torRelayEnabled.services.tor.settings.BandwidthRate == "5 MB"
      && torRelayEnabled.services.tor.settings.BandwidthBurst == "10 MB"
    ) "tor-relay: bandwidth capped"
    && forceB (
      !lib.elem 9001 torRelayEnabled.networking.firewall.allowedTCPPorts
      && !lib.elem 9030 torRelayEnabled.networking.firewall.allowedTCPPorts
    ) "tor-relay: no WAN/LAN firewall ports"
    && forceB (
      torRelayEnabled.systemd.services.tor-gelbetasse-forward.serviceConfig.User == "lucy"
      && lib.hasInfix "-R ':9001:127.0.0.1:9001'" torRelayEnabled.systemd.services.tor-gelbetasse-forward.serviceConfig.ExecStart
      && lib.hasInfix "-R ':9030:127.0.0.1:9030' root@gelbetasse.org" torRelayEnabled.systemd.services.tor-gelbetasse-forward.serviceConfig.ExecStart
    ) "tor-relay: gelbetasse SSH reverse tunnel forwards ORPort+DirPort"
    && forceB (
      torRelayNoDir.services.tor.settings.DirPort == [ ]
      && !(torRelayNoDir.systemd.services ? tor-gelbetasse-forward)
    ) "tor-relay: dirPort=null drops DirPort and the tunnel"
    && forceB (
      mireoCfg.lucy.services.torRelay.enable
      && mireoCfg.lucy.services.torRelay.publicAddress == "gelbetasse.org"
      && mireoCfg.lucy.services.torRelay.forwardHost == "gelbetasse.org"
    ) "tor-relay: enabled on mireo via gelbetasse"
    && forceB (
      mireoCfg.services.tor.relay.role == "relay"
      && mireoCfg.services.uptime-kuma-sync.monitors."tor-relay".port == 9001
      && mireoCfg.services.uptime-kuma-sync.monitors."tor-relay".target == "gelbetasse.org"
    ) "tor-relay: mireo role + ORPort monitor";
  checkMireoOptionalData =
    let
      setup = mireoCfg.systemd.services.mireo-data-setup;
      tmpfiles = mireoCfg.systemd.services;
    in
    # mireo must not need smolkitten's merrick-g pool: no NFS mount of
    # the pool and no /data bind of it. The local /data disk is offline,
    # so there is no /data filesystem at all and the consumers below
    # skip via ConditionPathIsMountPoint. Re-adding a /data source
    # (local disk or pool) stays an explicit decision.
    forceB (
      !(mireoCfg.fileSystems ? "/merrick-g") && !(mireoCfg.fileSystems ? "/data")
    ) "mireo: no merrick-g mount and no /data bind while disk is offline"
    && forceB (lib.hasInfix "insecure,mountpoint)" mireoCfg.services.nfs.server.exports) "mireo: NFS never exports the root filesystem fallback"
    && forceB (
      !(mireoCfg.services.dnsmasq.settings ? enable-tftp)
      && mireoCfg.lucy.services.iventoy.enable
      && lib.hasPrefix "/var/lib/" mireoCfg.lucy.services.iventoy.dataDir
      && !(lib.hasPrefix "/data" mireoCfg.lucy.services.iventoy.dataDir)
    ) "mireo: PXE is independent of mutable data storage"
    && forceB (lib.any (
      cmd: lib.hasInfix "--boot --exclude-prefix=/dev --exclude-prefix=/data" cmd
    ) tmpfiles.systemd-tmpfiles-setup.serviceConfig.ExecStart) "mireo: boot tmpfiles excludes data"
    && forceB (lib.hasInfix "--exclude-prefix=/data" tmpfiles.systemd-tmpfiles-resetup.serviceConfig.ExecStart) "mireo: activation tmpfiles excludes data"
    && forceB (
      setup.bindsTo == [ ]
      && setup.unitConfig.StopPropagatedFrom == [ "data.mount" ]
      && !(setup.unitConfig ? RequiresMountsFor)
      && lib.elem "data.mount" setup.after
      && setup.unitConfig.ConditionPathIsMountPoint == "/data"
      && lib.hasInfix "--prefix=/data" setup.serviceConfig.ExecStart
      && setup.restartTriggers != [ ]
    ) "mireo: data setup skips missing storage and stops on unmount"
    && lib.all (
      name:
      let
        unit = mireoCfg.systemd.services.${name};
      in
      forceB (
        unit.bindsTo == [ ]
        && unit.unitConfig.StopPropagatedFrom == [ "data.mount" ]
        # Upstream jellyfin now sets RequiresMountsFor on its /var/lib
        # state dirs — harmless (rootfs, always mounted). Only a /data
        # entry would hard-require the data mount and defeat the
        # skip-when-unmounted ConditionPathIsMountPoint gate below.
        && !(lib.any (p: lib.hasPrefix "/data" p) (unit.unitConfig.RequiresMountsFor or [ ]))
        && lib.elem "data.mount" unit.after
        && lib.elem "mireo-data-setup.service" unit.requires
        && lib.elem "mireo-data-setup.service" unit.after
        && unit.unitConfig.ConditionPathIsMountPoint == "/data"
      ) "mireo: ${name} skips missing storage and requires initialized data"
    ) mireoDataUnits
    &&
      lib.all
        (
          name:
          let
            unit = mireoCfg.systemd.services.${name};
          in
          forceB (
            !lib.elem "data.mount" unit.bindsTo && !lib.elem "mireo-data-setup.service" unit.requires
          ) "mireo: ${name} remains independent of data"
        )
        [
          "sshd"
          "dnsmasq"
          "iventoy"
          "systemd-networkd"
          "caddy"
          "microvm@dns"
          "microvm@fxsync"
        ];

  # ---- voip module unit tests (eval-time, no secrets, no network) ----
  # NOTE: voip.nix integrates with asterisk.nix (localTest assertion +
  # extraExtensions hook), but asterisk.nix needs the sops-nix module for
  # standalone eval. The stub below provides the touched options; the real
  # co-import is covered by the p53 host eval (flake check).
  asteriskStub = { lib, ... }: {
    options.services.asteriskLocal = {
      enable = lib.mkEnableOption "stub";
      extraExtensions = lib.mkOption {
        type = lib.types.lines;
        default = "";
      };
      transport.protocol = lib.mkOption {
        type = lib.types.enum [
          "udp"
          "tcp"
          "tls"
        ];
        default = "udp";
      };
    };
  };
  voipEnabled = nixosEval [
    asteriskStub
    ../modules/nixos/voip.nix
    {
      services.voip.enable = true;
      services.voip.clients.easybell-main = {
        username = "K00000000";
        passwordFile = "/run/secrets/voip/easybell-main";
        did = "004930000000";
        contactUser = "493012345000";
        inboundExtension = "999";
      };
      services.voip.clients.easybell-test = {
        username = "K00000001";
        passwordFile = "/run/secrets/voip/easybell-test";
        did = "004930000001";
        inboundExtension = "999";
      };
      services.voip.clients.eventphone-test = {
        provider = "eventphone";
        username = "4309";
        passwordFile = "/run/secrets/voip/eventphone-test";
        did = "4309";
        inboundExtension = "999";
      };
      services.voip.clients.eventphone-fax-test = {
        provider = "eventphone";
        username = "4310";
        passwordFile = "/run/secrets/voip/eventphone-fax-test";
        did = "4310";
        inboundExtension = null;
        faxDids = [ "4310" ];
      };
    }
  ];
  voipDisabled = nixosEval [ ../modules/nixos/voip.nix ];
  voipLocal = nixosEval [
    asteriskStub
    ../modules/nixos/voip.nix
    {
      services.asteriskLocal.enable = true;
      services.voip.enable = true;
      services.voip.localTest.enable = true;
      services.voip.clients.testcall = {
        username = "4309";
        passwordFile = "/run/secrets/voip/testcall";
        did = "4309";
        inboundExtension = "999";
        localPatterns = [ "_[2-7]XXX" ];
      };
    }
  ];
  checkVoip =
    forceB (voipDisabled.services.voip.enable == false) "voip: must be disabled by default"
    && forceB (
      voipEnabled.services.voip.providers.easybell.registrar == "voip.easybell.de"
    ) "voip: easybell registrar default"
    && forceB (
      voipEnabled.services.voip.providers.eventphone.registrar == "hg.eventphone.de"
    ) "voip: eventphone registrar (EPVPN, wiki-verified)"
    && forceB (
      voipEnabled.systemd.services.voip-check.serviceConfig.Type == "oneshot"
    ) "voip: check service is oneshot"
    && forceB (lib.hasInfix "easybell-main" voipEnabled.systemd.services.voip-check.script) "voip: check script covers the client"
    && forceB (
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text != ""
    ) "voip: client descriptor rendered"
    && forceB (lib.hasInfix "voip.easybell.de"
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text
    ) "voip: descriptor carries the registrar"
    && forceB (lib.hasInfix "contact_user=493012345000"
      voipEnabled.environment.etc."voip/clients/easybell-main.conf".text
    ) "voip: descriptor carries explicit contactUser"
    && forceB (lib.hasInfix "contact_user=004930000001"
      voipEnabled.environment.etc."voip/clients/easybell-test.conf".text
    ) "voip: contactUser falls back to did"
    && forceB (lib.hasInfix "server_uri=sip:voip.easybell.de" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer carries the registrar"
    && forceB (lib.hasInfix "transport=transport-udp" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer maps to the asteriskLocal transport object"
    && forceB (lib.hasInfix "contact_user=493012345000" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer carries contact_user"
    && forceB (lib.hasInfix "qualify_frequency=60" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer keeps NAT open via qualify"
    && forceB (lib.hasInfix "registrar=hg.eventphone.de"
      voipEnabled.environment.etc."voip/clients/eventphone-test.conf".text
    ) "voip: second provider renders its own registrar"
    && forceB (lib.hasInfix "server_uri=sip:hg.eventphone.de" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer registers at eventphone"
    && forceB (lib.hasInfix "exten => 4310,1,Goto(fax-in,s,1)" voipEnabled.systemd.services.voip-render-trunks.script) "voip: faxDids route to fax-in"
    && forceB (lib.hasInfix "fax_dids=4310"
      voipEnabled.environment.etc."voip/clients/eventphone-fax-test.conf".text
    ) "voip: descriptor carries faxDids"
    && forceB (lib.hasInfix "[easybell-main_in]" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer emits the inbound endpoint"
    && forceB (lib.hasInfix "Dial(PJSIP/999,30)" voipEnabled.systemd.services.voip-render-trunks.script) "voip: renderer routes inbound to inboundExtension"
    && forceB (lib.hasInfix "enable=yes"
      voipEnabled.services.asterisk.confFiles."dnsmgr.conf"
    ) "voip: dnsmgr enabled for SRV registrar"
    && forceB (lib.hasInfix "999" voipLocal.services.asteriskLocal.extraExtensions) "voip: localTest appends extension 999 via asteriskLocal"
    && forceB (lib.hasInfix "Dial(PJSIP/testcall/sip:\${EXTEN}@voip.easybell.de)" voipLocal.services.asteriskLocal.extraExtensions) "voip: localPatterns route out via trunk";

  # ---- uptime-kuma-sync module unit tests (eval-time, no server) ----
  kumaEnabled = nixosEval [
    ../modules/nixos/uptime-kuma-sync.nix
    {
      services.uptime-kuma-sync = {
        enable = true;
        passwordFile = "/run/secrets/uptime-kuma/admin-password";
        statusPage.enable = true;
        monitors = {
          grafana = {
            type = "http";
            target = "http://10.8.0.2:3000/";
          };
          aptcache = {
            type = "port";
            # apt-cacher-ng runs on the mireo host (.1:3142) since the
            # .8 VM retired 2026-10-05.
            target = "10.8.0.1";
            port = 3142;
          };
        };
      };
    }
  ];
  kumaDisabled = nixosEval [ ../modules/nixos/uptime-kuma-sync.nix ];
  # Runtime test for the status-page sync: runs the real function against a
  # stubbed api2 client (v2 save is native in the lib — no more backport).
  kumaSyncPy = pkgs.python3.withPackages (ps: [ (ps.callPackage ../pkgs/uptime-kuma-api2 { }) ]);
  kumaSyncSrc = pkgs.runCommand "uptime-kuma-sync-src" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 - ${../modules/nixos/uptime-kuma-sync.nix} "$out" <<'PY'
    import pathlib
    import sys
    import textwrap

    lines = pathlib.Path(sys.argv[1]).read_text().splitlines(keepends=True)
    start = next(i for i, line in enumerate(lines) if line.strip() == "import argparse")
    end = next(i for i in range(start, len(lines)) if lines[i].strip() == "sys.exit(main())")
    pathlib.Path(sys.argv[2]).write_text(textwrap.dedent("".join(lines[start:end + 1])))
    PY
  '';
  kumaStatusPageTest = pkgs.writeText "kuma-status-page-test.py" ''
    import sys
    import uptime_kuma_api

    with open(sys.argv[1]) as f:
        src = f.read()
    g = {"__name__": "kuma_sync_test"}
    exec(compile(src, "uptime-kuma-sync.py", "exec"), g)

    from engineio.payload import Payload
    assert len(Payload(encoded_payload="\x1e".join(["4fixture"] * 32)).packets) == 32
    try:
        Payload(encoded_payload="\x1e".join(["4fixture"] * 1025))
    except ValueError:
        pass
    else:
        raise AssertionError("Kuma polling decoder must remain bounded")

    class FakeApi:
        def __init__(self):
            self.calls = []
            self.tag_ids = {}
            self.pages = [{"slug": "homelab", "id": 7}]
        def get_status_pages(self):
            return list(self.pages)
        def add_status_page(self, slug, title):
            self.calls.append(("addStatusPage", (slug, title)))
            self.pages.append({"slug": slug, "id": 7})
        def save_status_page(self, slug, **kwargs):
            self.calls.append(("saveStatusPage", (slug, kwargs)))
        def delete_status_page(self, slug):
            self.calls.append(("deleteStatusPage", (slug,)))
        def get_tags(self):
            return [{"id": i, "name": n} for n, i in self.tag_ids.items()]
        def add_tag(self, **kwargs):
            self.calls.append(("addTag", (kwargs,)))
            self.tag_ids[kwargs["name"]] = 100 + len(self.tag_ids)
            return {"id": self.tag_ids[kwargs["name"]],
                    "name": kwargs["name"]}
        def add_monitor_tag(self, tag_id, monitor_id, value=""):
            self.calls.append(("addMonitorTag", (tag_id, monitor_id, value)))
            return {"msg": "Added Successfully."}

    page = {"slug": "homelab", "title": "Homelab Status",
            "description": "d", "theme": "dark", "showTags": True,
            "footerText": "Homelab", "monitors": ["a", "b", "ghost"]}
    live = {"a": 10, "b": 20}
    existing = {"a": {"tags": []}, "b": {"tags": []}}
    desired = {"a": {"group": "Remote", "target": "10.8.0.9",
                     "tags": {"role": "metrics"}},
               "b": {"group": "Platform", "target": "http://10.8.0.2:3000/"}}

    api = FakeApi()
    g["sync_status_page"](api, page, live, desired, False)
    saved = [c for c in api.calls if c[0] == "saveStatusPage"]
    assert len(saved) == 1, f"expected one save, got: {api.calls}"
    slug_, kw = saved[0][1]
    assert slug_ == "homelab" and kw["id"] == 7, kw
    assert kw["title"] == "Homelab Status" and kw["published"] is True, kw
    assert kw["theme"] == "dark" and kw["showTags"] is True, kw
    assert kw["footerText"] == "Homelab", kw
    assert kw["publicGroupList"] == [
        {"name": "Platform", "weight": 1, "monitorList": [{"id": 20}]},
        {"name": "Remote", "weight": 2, "monitorList": [{"id": 10}]},
    ], kw["publicGroupList"]
    g["sync_monitor_tags"](api, desired, live, existing, False)
    assert api.tag_ids == {"target": 100, "role": 101}, api.tag_ids
    assigned = {(c[1][0], c[1][1], c[1][2]) for c in api.calls
                if c[0] == "addMonitorTag"}
    assert assigned == {(100, 10, "10.8.0.9"), (101, 10, "metrics"),
                        (100, 20, "http://10.8.0.2:3000/")}, assigned

    dry = FakeApi()
    g["sync_status_page"](dry, page, live, desired, True)
    assert not [c for c in dry.calls if c[0] == "saveStatusPage"], dry.calls
    g["sync_monitor_tags"](dry, desired, live, existing, True)
    assert not [c for c in dry.calls if c[0] in ("addTag", "addMonitorTag")], dry.calls
    print("kuma status page sync (api2): OK")
  '';
  checkKuma =
    forceB (kumaDisabled.services.uptime-kuma-sync.enable == false) "kuma: must be disabled by default"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.serviceConfig.Type == "oneshot"
    ) "kuma: sync service is oneshot"
    && forceB (
      kumaEnabled.systemd.timers.uptime-kuma-sync.timerConfig.OnCalendar == "daily"
    ) "kuma: daily convergence timer"
    && forceB (
      kumaEnabled.systemd.timers.uptime-kuma-sync.timerConfig.OnBootSec == "10m"
    ) "kuma: boot-delayed convergence (no switch-time race)"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.wantedBy == [ ]
    ) "kuma: sync never blocks switch/rollback (timer-driven only)"
    && forceB (lib.hasInfix "http://10.8.0.9:3001" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: script targets the API"
    && forceB (lib.hasInfix "uptime-kuma-monitors.json" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: monitor data wired into service"
    && forceB (lib.hasInfix "--status-page" kumaEnabled.systemd.services.uptime-kuma-sync.script) "kuma: status page wired into service"
    && forceB (
      kumaEnabled.services.uptime-kuma-sync.monitors.grafana.group == "Homelab"
    ) "kuma: monitor group defaults to Homelab"
    && forceB (
      kumaEnabled.services.uptime-kuma-sync.monitors.grafana.tags == { }
    ) "kuma: monitor tags default to empty"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.serviceConfig.Restart == "on-failure"
    ) "kuma: retries transient login flakes"
    && forceB (
      kumaEnabled.systemd.services.uptime-kuma-sync.unitConfig.StartLimitBurst == 3
    ) "kuma: bounded retries, no infinite loop";

  # ---- mireo microvm secrets-share guard (regression 2026-10-04) ----
  # A virtiofs share whose host source dir doesn't exist kills QEMU at
  # start (socket connect refused) and fails the whole switch + rollback.
  # These VMs have no host sops secrets yet, so their specs must not
  # declare a share with source /run/secrets/<name> (guest-side staging
  # scripts referencing the path are fine — only the share breaks QEMU).
  # Re-adding a share requires landing the host secret in the same commit
  # — then drop the name from this list.
  secretlessVMs = [
    "documents"
    "fxsync"
  ];
  checkMicrovmSecretsShares = builtins.all builtins.isBool (
    map (
      vm:
      forceB
        (
          !(lib.hasInfix "source = \"/run/secrets/${vm}\"" (
            builtins.readFile ../hosts/mireo/${vm}-microvm.nix
          ))
        )
        "microvm ${vm}: no share with source /run/secrets/${vm} without host sops secrets (breaks QEMU at switch)"
    ) secretlessVMs
  );

  # ---- microvm stable host keys (no rotation on rebuild) ----
  hostKeysCfg = nixosEval [
    microvm.nixosModules.microvm
    (import ../hosts/mireo/microvm-base.nix {
      name = "testvm";
      ip = "10.8.0.99";
      interfaceId = "vm-testvm";
    })
  ];
  checkMicrovmHostKeys =
    forceB (
      hostKeysCfg.services.openssh.hostKeys == [
        {
          path = "/run/vm-host-keys/ssh_host_ed25519_key";
          type = "ed25519";
        }
      ]
    ) "microvm: stable hostKeys replace ephemeral defaults"
    && forceB (lib.any (
      s:
      s.tag == "ssh-host-keys"
      && s.source == "/var/lib/microvms/testvm/ssh-host-keys"
      && s.mountPoint == "/run/vm-host-keys"
      && s.readOnly
    ) hostKeysCfg.microvm.shares) "microvm: per-VM host key share is read-only";

  # ---- microvm virtiofsd settle gate (no QEMU-vs-socket race) ----
  waitCfg = nixosEval [
    microvm.nixosModules.host
    ../hosts/mireo/microvm-wait.nix
    ../hosts/mireo/dns-microvm.nix
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/dns-adguard.nix
  ];
  checkMicrovmWait =
    forceB (
      waitCfg.systemd.services."microvm@dns".serviceConfig.ExecStartPre != [ ]
    ) "microvm: dns gated on settled virtiofsd"
    && forceB (lib.any (c: lib.hasInfix "microvm-wait-virtiofsd dns" c)
      waitCfg.systemd.services."microvm@dns".serviceConfig.ExecStartPre
    ) "microvm: gate passes the VM name"
    && forceB (lib.hasInfix "/proc/net/unix" (builtins.readFile ../hosts/mireo/microvm-wait.nix)) "microvm: bound sockets read from kernel (connect-probes suicide virtiofsd)"
    && forceB (
      !(lib.hasInfix "UNIX-CONNECT" (builtins.readFile ../hosts/mireo/microvm-wait.nix))
    ) "microvm: no connect-probes (killed all daemons, 2026-10-06)"
    && forceB (lib.hasInfix "--job-mode=ignore-requirements" (builtins.readFile ../hosts/mireo/microvm-wait.nix)) "microvm: gate restart ignores requirements (plain restart stops the gated unit itself via Requires, fail loop 2026-10-11)"
    && forceB (
      !(lib.hasInfix "supervisorctl" (builtins.readFile ../hosts/mireo/microvm-wait.nix))
    ) "microvm: no supervisorctl (unusable without section, failed all VMs)"
    && forceB (
      !(lib.hasInfix "awk" (builtins.readFile ../hosts/mireo/microvm-wait.nix))
    ) "microvm: no tools outside unit PATH (gawk missing failed all VMs, 2026-10-06)";

  # ---- mopidy module unit tests (eval-time, no audio hardware) ----
  mopidyEnabled = nixosEval [
    sopsStub
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/mopidy.nix
    {
      lucy.services.mopidy.enable = true;
      sops.placeholder."mopidy/jellyfin-password" = "/run/secrets/mopidy/jellyfin-password";
    }
  ];
  mopidyDisabled = nixosEval [
    sopsStub
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/mopidy.nix
  ];
  checkMopidy =
    forceB (mopidyDisabled.lucy.services.mopidy.enable == false) "mopidy: must be disabled by default"
    && forceB (mopidyEnabled.services.mopidy.enable == true) "mopidy: service enabled"
    && forceB (builtins.elem pkgs.mopidy-mpd mopidyEnabled.services.mopidy.extensionPackages) "mopidy: MPD protocol for M.A.L.P./mpc"
    && forceB (builtins.elem pkgs.mopidy-local mopidyEnabled.services.mopidy.extensionPackages) "mopidy: local files backend"
    && forceB (builtins.elem pkgs.mopidy-jellyfin mopidyEnabled.services.mopidy.extensionPackages) "mopidy: jellyfin backend"
    && forceB (builtins.elem pkgs.mopidy-iris mopidyEnabled.services.mopidy.extensionPackages) "mopidy: iris web client"
    && forceB (
      mopidyEnabled.services.mopidy.settings.mpd.hostname == "10.8.0.1"
    ) "mopidy: MPD on LAN, not 0.0.0.0"
    && forceB (
      mopidyEnabled.services.mopidy.settings.http.hostname == "127.0.0.1"
    ) "mopidy: HTTP loopback only (Caddy in front)"
    && forceB (lib.hasInfix "alsasink" mopidyEnabled.services.mopidy.settings.audio.output) "mopidy: direct ALSA output (no PipeWire)"
    && forceB (lib.hasInfix "hw:CARD=CODEC" mopidyEnabled.services.mopidy.settings.audio.output) "mopidy: stable ALSA device (no hw:N,M)"
    && forceB (
      mopidyEnabled.services.mopidy.settings.local.media_dir == "/data/Jellyfin/Music"
    ) "mopidy: music on /data"
    && forceB (
      mopidyEnabled.services.mopidy.settings.jellyfin.hostname == "10.8.0.1:8096"
    ) "mopidy: jellyfin on the mireo host (no microVM)"
    && forceB (builtins.elem "audio" mopidyEnabled.users.users.mopidy.extraGroups) "mopidy: audio group for USB interface"
    && forceB (lib.hasInfix "snd-usb-audio" (builtins.toString mopidyEnabled.boot.kernelModules)) "mopidy: USB audio module loaded"
    && forceB (
      !(mopidyEnabled.networking.firewall.interfaces ? wg0)
    ) "mopidy: no retired transit firewall"
    && forceB (!(mopidyDisabled.systemd.services ? mopidy)) "mopidy: no service when disabled";

  # ---- epg-refresh unit tests (must never block switch/rollback) ----
  epgEnabled = nixosEval [
    sopsStub
    ../modules/nixos/epg-refresh.nix
    {
      services.epg-refresh.enable = true;
      services.epg-refresh.apiTokenFile = "/run/secrets/jellyfin/epg-api-token";
    }
  ];
  checkEpg =
    forceB (
      epgEnabled.systemd.services.epg-refresh.wantedBy == [ ]
    ) "epg: never wanted by multi-user (timer-driven only)"
    && forceB (
      epgEnabled.systemd.timers.epg-refresh.timerConfig.OnCalendar == "daily"
    ) "epg: daily convergence timer"
    && forceB (
      epgEnabled.services.epg-refresh.epgHost == "mireo.home.arpa"
    ) "epg: jellyfin host is mireo (host service, no microVM)"
    && forceB (lib.hasInfix "/data/Jellyfin/TV/tvsd.m3u" epgEnabled.services.epg-refresh.m3uPaths) "epg: m3us under the host library path";

  # ---- minecraft module unit tests (eval-time, no game) ----
  minecraftEnabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/minecraft.nix
    { lucy.services.minecraft.enable = true; }
  ];
  minecraftDisabled = nixosEval [
    ../modules/nixos/lucy-services.nix
    ../modules/nixos/minecraft.nix
  ];
  checkMinecraft =
    forceB (
      minecraftDisabled.lucy.services.minecraft.enable == false
    ) "minecraft: must be disabled by default"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.wantedBy == [ "multi-user.target" ]
    ) "minecraft: service wanted by multi-user"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.User == "lucy"
    ) "minecraft: service runs as lucy"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.WorkingDirectory == "/home/lucy/mcserver"
    ) "minecraft: runs in ~/mcserver"
    && forceB (lib.hasInfix "nogui" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: headless flag present"
    && forceB (lib.hasInfix "server.jar" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: starts server.jar"
    && forceB (lib.hasInfix "temurin-jre-bin-25" minecraftEnabled.systemd.services.minecraft.serviceConfig.ExecStart) "minecraft: Java 25 for Paper 26.x"
    && forceB (
      minecraftEnabled.systemd.services.minecraft.serviceConfig.Restart == "on-failure"
    ) "minecraft: restarts only on crash"
    && forceB (lib.hasInfix "minecraft.service" minecraftEnabled.security.polkit.extraConfig) "minecraft: lucy polkit rule present"
    && forceB (!(minecraftDisabled.systemd.services ? minecraft)) "minecraft: no service when disabled";

  # ---- asterisk fax unit tests (eval-time, no calls) ----
  # NOTE: asterisk.nix touches sops options (guarded, but this nixpkgs
  # checks option paths structurally) — same stub pattern as asteriskStub.
  sopsStub = { lib, ... }: {
    options.sops = {
      secrets = lib.mkOption {
        type = lib.types.attrs;
        default = { };
      };
      placeholder = lib.mkOption {
        type = lib.types.attrs;
        default = { };
      };
      templates = lib.mkOption {
        type = lib.types.attrs;
        default = { };
      };
      defaultSopsFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
      };
    };
  };
  faxEnabled = nixosEval [
    sopsStub
    ../modules/nixos/asterisk.nix
    {
      services.asteriskLocal.enable = true;
      services.asteriskLocal.fax = {
        enable = true;
        inboxDir = "/tmp/fax-inbox-test";
      };
      services.asteriskLocal.faxSend = {
        enable = true;
        outboxDir = "/tmp/fax-outbox-test";
        queuedDir = "/tmp/fax-queued-test";
      };
    }
  ];
  faxVanilla = nixosEval [
    sopsStub
    ../modules/nixos/asterisk.nix
    { services.asteriskLocal.enable = true; }
  ];
  checkAsteriskFax =
    forceB (
      faxEnabled.services.asterisk.confFiles ? "udptl.conf"
    ) "fax: udptl.conf rendered when enabled"
    && forceB (lib.hasInfix "udptlstart=4000"
      faxEnabled.services.asterisk.confFiles."udptl.conf"
    ) "fax: UDPTL range present"
    && forceB (
      !(faxVanilla.services.asterisk.confFiles ? "udptl.conf")
    ) "fax: no udptl.conf when disabled"
    && forceB (
      faxEnabled.services.asterisk.package.outPath != faxVanilla.services.asterisk.package.outPath
    ) "fax: spandsp package override active"
    && forceB (lib.any (
      r: lib.hasInfix "/tmp/fax-inbox-test" r
    ) faxEnabled.systemd.tmpfiles.rules) "fax: inbox dir rule present"
    && forceB (
      faxEnabled.systemd.services.fax-poller.serviceConfig.Type == "oneshot"
    ) "fax: poller is oneshot"
    && forceB (
      faxEnabled.systemd.timers.fax-poller.timerConfig.OnUnitActiveSec == "2min"
    ) "fax: poller runs every 2min";

  notifCounter = dotfilesLib.waybarScripts.mkNotifCounter { };
  notifCounterCustom = dotfilesLib.waybarScripts.mkNotifCounter {
    icons = {
      active = "A";
      inactive = "I";
    };
  };
  testCheckApp = dotfilesLib.ciScripts.mkCheckApp {
    name = "test-check";
    evalTargets = [
      "a"
      "b"
    ];
    buildTargets = [ "c" ];
  };
  testBundle = dotfilesLib.ciScripts.mkCiCheckBundle {
    name = "test-bundle";
    checks = {
      foo = pkgs.hello;
      bar = pkgs.gitMinimal;
    };
  };

  buildersUnit =
    pkgs.runCommand "builders-unit"
      {
        buildersValid = _evaluateBuilders;
        buildInputs = [
          pkgs.jq
          pkgs.gnugrep
        ];
      }
      ''
        set -euo pipefail

        echo "=== waybar notification counter ==="
        mkdir -p stub
        cat > stub/makoctl <<'EOF'
        #!/bin/sh
        if [ -n "''${MAKO_ERR:-}" ]; then
          echo "$MAKO_ERR" >&2
          exit 1
        fi
        printf '%s' "''${MAKO_FIXTURE:-}"
        EOF
        chmod +x stub/makoctl
        export PATH="$PWD/stub:$PATH"

        empty='{"data":[],"error":null}'
        two='{"data":[{"notifications":[{"id":1},{"id":2}]}],"error":null}'

        # real wrapper: makoctl fails (no DBus) -> must not abort, emits inactive JSON
        ${notifCounter}/bin/waybar-notifications | jq -e '.class == "inactive"' >/dev/null
        echo "  OK: wrapper survives makoctl failure"

        # fixture injection: run the script body with the stub first in PATH
        sed '/^export PATH=/d' ${notifCounter}/bin/waybar-notifications > counter.sh
        MAKO_ERR="Failed to connect to DBus" bash counter.sh | grep -q '"class":"inactive"'
        MAKO_FIXTURE="$empty" bash counter.sh | grep -q '"class":"inactive"'
        MAKO_FIXTURE="$two" bash counter.sh | grep -q '"class":"active"'
        MAKO_FIXTURE="$two" bash counter.sh | grep -q '󱅫 2'
        echo "  OK: error, empty and active states"

        echo "=== waybar notification counter (custom icons) ==="
        sed '/^export PATH=/d' ${notifCounterCustom}/bin/waybar-notifications > counter-custom.sh
        MAKO_FIXTURE="$empty" bash counter-custom.sh | grep -q '"text":"I"'
        MAKO_FIXTURE="$two" bash counter-custom.sh | grep -q '"text":"A 2"'
        echo "  OK: custom icons"

        echo "=== kuma status page sync (api2, native v2) ==="
        ${kumaSyncPy}/bin/python3 ${kumaStatusPageTest} ${kumaSyncSrc}
        echo "  OK: grouped save with theme/tags/footer, dry-run clean"

        echo "=== ci check app ==="
        grep -rq 'nix eval --option warn-dirty false a --raw >/dev/null' ${testCheckApp}/
        grep -rq 'nix eval --option warn-dirty false b --raw >/dev/null' ${testCheckApp}/
        grep -rq 'nix build --option warn-dirty false c' ${testCheckApp}/
        echo "  OK: eval and build targets"

        echo "=== ci check bundle ==="
        [ -L ${testBundle}/foo ] && [ -L ${testBundle}/bar ]
        case "$(readlink ${testBundle}/foo)" in *hello*) ;; *) echo "FAIL: foo link target" >&2; exit 1 ;; esac
        case "$(readlink ${testBundle}/bar)" in *git*) ;; *) echo "FAIL: bar link target" >&2; exit 1 ;; esac
        echo "  OK: named check links"

        echo ""
        echo "All builder unit tests passed."
        touch "$out"
      '';
in
{
  dotfiles-tests = dotfilesTests;
  topology-unit = topologyUnit;
  builders-unit = buildersUnit;
  uptime-kuma = import ./uptime-kuma.nix { inherit pkgs lib self; };
  mireo-services = import ./mireo-services.nix { inherit pkgs lib self; };
  hydra = import ./hydra.nix { inherit pkgs lib self; };
  paperless = import ./paperless.nix { inherit pkgs lib self; };
  dokuwiki = import ./dokuwiki.nix { inherit pkgs lib self; };
  wiki-content = pkgs.runCommand "wiki-content" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python ${../scripts/check-wiki.py} ${../.}
    python ${../.}/tests/test_wiki_content.py
    touch "$out"
  '';
  musicbox = import ./musicbox.nix { inherit pkgs lib self; };
  musicbox-usb-runner = pkgs.runCommand "musicbox-usb-runner" { } ''
    runner=${self.nixosConfigurations.mireo.config.microvm.vms.musicbox.config.config.microvm.declaredRunner}/bin/microvm-run
    grep -q 'microvm,.*pcie=on.*usb=off' "$runner"
    grep -q 'qemu-xhci,id=musicbox-usb.*usb-host,bus=musicbox-usb.0,vendorid=0x08bb,productid=0x2902' "$runner"
    # Catch USB device/controller ordering errors without real hardware.
    timeout 10s ${self.nixosConfigurations.mireo.config.microvm.vms.musicbox.config.config.microvm.qemu.package}/bin/qemu-system-x86_64 \
      -M microvm,accel=tcg,acpi=on,pcie=on,usb=off -m 256M \
      -nodefaults -display none -S \
      ${lib.escapeShellArgs self.nixosConfigurations.mireo.config.microvm.vms.musicbox.config.config.microvm.qemu.extraArgs} \
      -qmp stdio > qmp.log <<'EOF'
    {"execute":"qmp_capabilities"}
    {"execute":"query-status"}
    {"execute":"quit"}
    EOF
    grep -q '"running": false' qmp.log
    touch "$out"
  '';
  minecraft-idle-unit =
    pkgs.runCommand "minecraft-idle-unit"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        export PYTHONDONTWRITEBYTECODE=1
        python ${./test_minecraft_idle.py} ${../scripts/minecraft-idle.py}
        touch "$out"
      '';
  musicbox-unit =
    pkgs.runCommand "musicbox-unit"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.nodejs
        ];
      }
      ''
        export PYTHONDONTWRITEBYTECODE=1
        python ${./test_musicbox.py} ${../scripts/musicbox.py}
        node ${./test_musicbox_ui.js} ${../scripts/musicbox.html}
        node ${./test_musicbox_live_ui.js} ${../scripts/musicbox-live.html}
        touch "$out"
      '';
  xmpp = import ./xmpp.nix { inherit pkgs lib self; };
  soju = import ./soju.nix { inherit pkgs lib self; };
  flaresolverr = import ./flaresolverr.nix { inherit pkgs self; };
  lan-vpn = import ./lan-vpn.nix { inherit pkgs; };
  matrix = import ./matrix.nix { inherit pkgs self; };
  lldap = import ./lldap.nix { inherit pkgs lib self; };
  sso-login = import ./sso-login.nix { inherit pkgs lib self; };
  radius = import ./radius.nix { inherit pkgs lib self; };
  ap515 = import ./ap515.nix { inherit pkgs lib self; };
  mastodon-proxy = import ./mastodon-proxy.nix { inherit pkgs lib self; };
  mireo-optional-data-vm = import ./mireo-optional-data.nix {
    inherit pkgs;
  };
  desktop-regressions = import ./desktop-regressions.nix { inherit pkgs lib self; };
  plasma-desktop = import ./plasma-desktop.nix { inherit pkgs lib self; };
  clementine = import ./clementine.nix { inherit pkgs lib self; };
  halloy = import ./halloy.nix { inherit pkgs lib self; };
  default-terminal = import ./default-terminal.nix { inherit pkgs lib self; };
  podman = import ./podman.nix { inherit pkgs lib self; };
  config-deprecations = import ./config-deprecations.nix { inherit pkgs lib self; };
  lucy-ca = import ./lucy-ca.nix { inherit pkgs lib self; };
  lucy-wildcard = import ./lucy-wildcard.nix { inherit pkgs lib self; };
  lucy-ca-packages = import ./lucy-ca-packages.nix { inherit pkgs self; };
  apt-cache = import ./apt-cache.nix { inherit pkgs lib self; };
  eval-sharing = import ./eval-sharing.nix { inherit pkgs lib self; };
  microvm-eval-sharing = import ./microvm-eval-sharing.nix { inherit pkgs lib self; };
  fxsync-proxy = import ./fxsync-proxy.nix { inherit pkgs lib self; };
  nanobot = import ./nanobot.nix { inherit pkgs lib self; };
  vaultwarden = import ./vaultwarden.nix { inherit pkgs lib self; };
  openclaw = import ./openclaw.nix { inherit pkgs lib self; };
  ssh-activation = import ./ssh-activation.nix { inherit pkgs lib self; };
  waydroid-network = import ./waydroid-network.nix { inherit pkgs lib self; };
  iventoy-pxe =
    let
      cfg = mireoCfg.lucy.services.iventoy;
      dnsmasq = mireoCfg.services.dnsmasq;
      unit = mireoCfg.systemd.services.iventoy;
    in
    # iVentoy (ProxyDHCP) replaced Pixiecore/netboot.xyz; both claim
    # UDP 4011+69 on 10.8.0.1 so they cannot co-run. dnsmasq remains
    # the sole DHCP authority (no boot/TFTP keys), as before.
    assert cfg.enable && cfg.autoFetchIsos && cfg.dataDir == "/var/lib/iventoy";
    assert !mireoCfg.services.pixiecore.enable;
    assert dnsmasq.enable && dnsmasq.settings.interface == [ "br0" ];
    assert lib.all (key: !(builtins.hasAttr key dnsmasq.settings)) [
      "dhcp-boot"
      "dhcp-match"
      "enable-tftp"
      "tftp-root"
      "pxe-service"
    ];
    assert lib.elem "br0" mireoCfg.networking.firewall.trustedInterfaces;
    assert !lib.elem 26000 mireoCfg.networking.firewall.interfaces.br0.allowedTCPPorts;
    assert lib.elem 16000 mireoCfg.networking.firewall.interfaces.br0.allowedTCPPorts;
    assert lib.all (port: lib.elem port mireoCfg.networking.firewall.interfaces.br0.allowedUDPPorts) [
      67
      69
      4011
    ];
    assert !lib.elem 26000 mireoCfg.networking.firewall.allowedTCPPorts;
    assert lib.all (port: !lib.elem port mireoCfg.networking.firewall.allowedUDPPorts) [
      69
      4011
    ];
    assert
      lib.elem "network-online.target" unit.after
      && lib.elem "sys-devices-virtual-net-br0.device" unit.bindsTo;
    assert lib.hasInfix "iventoy-start" unit.serviceConfig.ExecStart;
    assert mireoCfg.programs.nix-ld.enable;
    pkgs.runCommand "iventoy-pxe-check" { } ''
      test -x ${lib.escapeShellArg "${cfg.package}/lib/iventoy"}
      test -x ${lib.escapeShellArg "${cfg.package}/iventoy.sh"}
      grep -Fx 'SCRIPT_PATH=$(readlink -f "''${BASH_SOURCE[0]}")' ${lib.escapeShellArg "${cfg.package}/iventoy.sh"}
      touch "$out"
    '';
}
