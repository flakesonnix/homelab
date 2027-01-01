{
  pkgs,
  lib,
  self,
  microvm,
  nixweave,
  nixhearth,
  dotfilesLib,
  ...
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
      homePkgs = builtins.attrNames (dotfilesLib.mkPackageRegistry ../data/packages "home");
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

  # Eval-surface smoke: force both host toplevel drvPaths plus the
  # formatter and devShell drvPaths. Plain strings/bools carry no store
  # context, so nothing builds here -- build smoke lives in the flake
  # deployChecks and the CI eval step.
  _evaluateSurface = builtins.seq self.nixosConfigurations.p53.config.system.build.toplevel.drvPath (
    builtins.seq self.nixosConfigurations.mireo.config.system.build.toplevel.drvPath (
      builtins.seq self.formatter.${pkgs.stdenv.hostPlatform.system}.drvPath (
        builtins.seq self.devShells.${pkgs.stdenv.hostPlatform.system}.default.drvPath true
      )
    )
  );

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
      {
        formattingCheck = (import (nixweave.outPath + "/lib/formatting.nix") { inherit pkgs; }).check self;
        dataModelValid = _evaluateDataModel;
        surfaceValid = _evaluateSurface;
      }
      ''
        set -euo pipefail

        echo "=== Data-model integrity ==="
        echo "  roles: ${builtins.toString (builtins.attrNames allRoles)}"
        echo "  bundles: ${builtins.toString (builtins.attrNames allBundles)}"
        echo "  presets: ${builtins.toString (builtins.attrNames allPresets)}"
        echo "  all references valid"

        echo ""
        echo "=== Eval surface verification ==="
        echo "  hosts, formatter, devShell: evaluated (drvPaths forced)"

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
  # Per-topic stub evals live in tests/builders/<topic>.nix and are
  # exposed as builders-<topic> checks below. Host-config asserts
  # (ollama/nom/mireo/tor-tail) stay in this aggregator.
  inherit (import ./builders/_common.nix { inherit pkgs lib dotfilesLib; })
    nixosEval
    forceB
    ;
  buildersKeygen = import ./builders/keygen.nix {
    inherit
      pkgs
      lib
      self
      microvm
      dotfilesLib
      ;
  };
  buildersIventoy = import ./builders/iventoy.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersTor = import ./builders/tor.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersVoip = import ./builders/voip.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersKuma = import ./builders/kuma.nix {
    inherit
      pkgs
      lib
      self
      microvm
      nixhearth
      ;
  };
  buildersHostkeysWait = import ./builders/hostkeys-wait.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersMopidy = import ./builders/mopidy.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersEpg = import ./builders/epg.nix {
    inherit
      pkgs
      lib
      self
      microvm
      nixhearth
      ;
  };
  buildersMinecraft = import ./builders/minecraft.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  buildersTvheadend = import ./builders/tvheadend.nix {
    inherit
      pkgs
      lib
      self
      microvm
      ;
  };
  pythonChecks = import ./python-checks.nix {
    inherit
      pkgs
      lib
      self
      microvm
      nixhearth
      ;
  };
  inherit (buildersTor) torRelayEnabled torRelayDisabled torRelayNoDir;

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
  # Voice stack is live on mireo since 2026-12-31 (PBX + trunks + fax +
  # phone WebUI/WebSIP); pin it so a silent disable is caught. Detail
  # assertions (WebRTC transport, fax preloads, /ws proxy, DNS) live in
  # tests/phone.nix.
  checkMireoVoiceEnabled =
    forceB (
      mireoCfg.services.asteriskLocal.enable && mireoCfg.services.voip.enable
    ) "mireo: asteriskLocal and voip enabled"
    && forceB mireoCfg.services.asterisk.enable "mireo: nixpkgs asterisk service enabled"
    && forceB (
      (mireoCfg.systemd.services ? asterisk) && (mireoCfg.systemd.services ? fax-poller)
    ) "mireo: asterisk/fax units present"
    && forceB (
      mireoCfg.services.phoneWebui.enable && (mireoCfg.systemd.services ? phone-webui)
    ) "mireo: phone WebUI enabled with unit";

  # ---- tor-relay module unit tests (eval-time, no relay traffic) ----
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

  mkBuilderCheck =
    name: valid:
    pkgs.runCommand "builders-${name}" { buildersValid = valid; } ''
      touch "$out"
    '';

  buildersEvalChecks = {
    keygen = buildersKeygen.checkKeygen;
    keygen-raw = buildersKeygen.checkKeygenRaw;
    voip = buildersVoip.checkVoip;
    asterisk-fax = buildersVoip.checkAsteriskFax;
    asterisk-webrtc = buildersVoip.checkWebRtc;
    kuma = buildersKuma.checkKuma;
    mopidy = buildersMopidy.checkMopidy;
    minecraft = buildersMinecraft.checkMinecraft;
    epg = buildersEpg.checkEpg;
    tvheadend = buildersTvheadend.checkTvheadend;
    iventoy = buildersIventoy.checkIventoy;
    tor-relay = checkTorRelay;
    microvm-host-keys = buildersHostkeysWait.checkMicrovmHostKeys;
    microvm-wait = buildersHostkeysWait.checkMicrovmWait;
    microvm-secrets-shares = checkMicrovmSecretsShares;
    ollama = checkOllama;
    nom-aliases = checkNomAliases;
    mireo-voice = checkMireoVoiceEnabled;
    mireo-optional-data = checkMireoOptionalData;
  };

  buildersRuntimeChecks = {
    waybar-notifications =
      pkgs.runCommand "builders-waybar-notifications"
        {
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

            touch "$out"
        '';
    kuma-status-page = pythonChecks.kuma-status-page-test;
    ci-check-app = pkgs.runCommand "builders-ci-check-app" { } ''
      set -euo pipefail
      echo "=== ci check app ==="
      grep -rq 'nix eval --option warn-dirty false a --raw >/dev/null' ${testCheckApp}/
      grep -rq 'nix eval --option warn-dirty false b --raw >/dev/null' ${testCheckApp}/
      grep -rq 'nix build --option warn-dirty false c' ${testCheckApp}/
      echo "  OK: eval and build targets"

      touch "$out"
    '';
    ci-check-bundle = pkgs.runCommand "builders-ci-check-bundle" { } ''
      set -euo pipefail
      echo "=== ci check bundle ==="
      [ -L ${testBundle}/foo ] && [ -L ${testBundle}/bar ]
      case "$(readlink ${testBundle}/foo)" in *hello*) ;; *) echo "FAIL: foo link target" >&2; exit 1 ;; esac
      case "$(readlink ${testBundle}/bar)" in *git*) ;; *) echo "FAIL: bar link target" >&2; exit 1 ;; esac
      echo "  OK: named check links"

      touch "$out"
    '';
  };

  buildersChecks =
    lib.mapAttrs' (n: v: {
      name = "builders-${n}";
      value = mkBuilderCheck n v;
    }) buildersEvalChecks
    // lib.mapAttrs' (n: v: {
      name = "builders-${n}";
      value = v;
    }) buildersRuntimeChecks;
in
{
  dotfiles-tests = dotfilesTests;
  topology-unit = topologyUnit;
  uptime-kuma = import ./uptime-kuma.nix {
    inherit
      pkgs
      lib
      self
      nixhearth
      ;
  };
  mireo-services = import ./mireo-services.nix { inherit pkgs lib self; };
  hydra = import ./hydra.nix { inherit pkgs lib self; };
  paperless = import ./paperless.nix { inherit pkgs lib self; };
  dokuwiki = import ./dokuwiki.nix { inherit pkgs lib self; };
  inherit (pythonChecks) wiki-content;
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
  inherit (pythonChecks) minecraft-idle-unit musicbox-unit meow-unit;
  xmpp = import ./xmpp.nix { inherit pkgs lib self; };
  soju = import ./soju.nix { inherit pkgs lib self; };
  flaresolverr = import ./flaresolverr.nix { inherit pkgs self; };
  lan-vpn = import ./lan-vpn.nix { inherit pkgs; };
  lan-vpn-unit = import ./lan-vpn-unit.nix { inherit pkgs; };
  matrix = import ./matrix.nix { inherit pkgs self; };
  lldap = import ./lldap.nix { inherit pkgs lib self; };
  sso-login = import ./sso-login.nix { inherit pkgs lib self; };
  radius = import ./radius.nix { inherit pkgs lib self; };
  ap515 = import ./ap515.nix {
    inherit
      pkgs
      lib
      self
      nixhearth
      ;
  };
  ff-bb-firmware = import ./ff-bb-firmware.nix { inherit pkgs lib self; };
  ap515webui = import ./ap515-webui.nix { inherit pkgs lib self; };
  opencode-webui = import ./opencode-webui.nix { inherit pkgs lib self; };
  fritzbox = import ./fritzbox.nix {
    inherit
      pkgs
      lib
      self
      nixhearth
      ;
  };
  sops-string-types = import ./sops-string-types.nix { inherit pkgs self; };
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
  eval-sharing = import ./eval-sharing.nix {
    inherit
      pkgs
      lib
      self
      nixweave
      ;
  };
  microvm-eval-sharing = import ./microvm-eval-sharing.nix { inherit pkgs lib self; };
  fxsync-proxy = import ./fxsync-proxy.nix { inherit pkgs lib self; };
  nanobot = import ./nanobot.nix { inherit pkgs lib self; };
  vaultwarden = import ./vaultwarden.nix { inherit pkgs lib self; };
  mail = import ./mail.nix { inherit pkgs lib self; };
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
// buildersChecks
