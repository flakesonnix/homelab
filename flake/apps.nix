{
  pkgs,
  system,
  self,
  deploy-rs,
  dotfilesLib,
}:
let
  mkApp = description: package: binary: {
    type = "app";
    program = "${package}/bin/${binary}";
    meta.description = description;
  };
  rebuild = pkgs.writeShellApplication {
    name = "rebuild";
    runtimeInputs = [ pkgs.nh ];
    text = "nh os switch";
  };
  deploy =
    host:
    pkgs.writeShellApplication {
      name = "deploy-${host}";
      runtimeInputs = [ deploy-rs.packages.${system}.default ];
      text = "deploy .#${host}";
    };
  evalValues = {
    formatter = self.formatter.${system}.drvPath;
    devShell = self.devShells.${system}.default.drvPath;
    rebuild = self.apps.${system}.rebuild.type;
  };
  check = dotfilesLib.ciScripts.mkCheckApp {
    name = "check";
    inherit evalValues;
    # full-ci-checks already includes dotfiles-tests.
    buildTargets = [ ".#full-ci-checks" ];
  };
  checkLight = dotfilesLib.ciScripts.mkCheckApp {
    name = "check-light";
    inherit evalValues;
  };
  checkFull = dotfilesLib.ciScripts.mkCheckApp {
    name = "check-full";
    buildTargets = [ ".#full-ci-checks" ];
  };
  update = pkgs.writeShellApplication {
    name = "update";
    text = "nix flake update";
  };
  # Labels for the existing interactive launcher, not a second command registry.
  ffBBBuild = pkgs.callPackage ../pkgs/ff-bb-firmware/build-app.nix { };
  meowPkg = pkgs.callPackage ../pkgs/meow { };
  menuEntries = {
    ff-bb-build = "Build custom Falter firmware for ff-bb";
    rebuild = "Rebuild local p53 via nh";
    deploy-p53 = "Deploy p53 via deploy-rs to localhost";
    deploy-mireo = "Deploy mireo via deploy-rs to 10.8.0.1";
    check = "Run evaluation and full CI checks";
    check-light = "Fast eval-surface checks";
    check-full = "Full CI check builds";
    update = "Update flake inputs";
    setup-sops = "Generate sops-nix age key pair";
    topology = "Build network/host topology SVGs";
    meow = "Homelab launcher + status (meow)";
  };
  menu = pkgs.writeShellApplication {
    name = "menu";
    runtimeInputs = [ pkgs.fzf ];
    text = ''
      entries='${
        pkgs.lib.concatStringsSep "\n" (pkgs.lib.mapAttrsToList (n: d: "${n}|${d}") menuEntries)
      }'
      choice=$(printf '%s\n' "$entries" | fzf --delimiter='|' --with-nth=2 --prompt='run> ')
      [ -z "$choice" ] && exit 0
      name=''${choice%%|*}
      # topology is a package, not an app: `nix run` can never work for it.
      case "$name" in
        topology) exec nix build ".#topology" ;;
        *) exec nix run ".#$name" ;;
      esac
    '';
  };
in
{
  rebuild = mkApp "Rebuild the p53 host via nh" rebuild "rebuild";
  check = mkApp "Run evaluation and full CI checks" check "check";
  check-light = mkApp "Run light flake surface checks" checkLight "check-light";
  check-full = mkApp "Run full CI check builds" checkFull "check-full";
  update = mkApp "Update flake inputs" update "update";
  deploy-p53 = mkApp "Deploy p53 via deploy-rs to localhost" (deploy "p53") "deploy-p53";
  ff-bb-build = mkApp "Build lucy's custom Falter firmware for ff-bb" ffBBBuild "ff-bb-build";
  deploy-mireo = mkApp "Deploy mireo via deploy-rs to 10.8.0.1" (deploy "mireo") "deploy-mireo";
  setup-sops =
    mkApp "Generate sops-nix age key pair" (dotfilesLib.mkSetupSops "setup-sops" "p53")
      "setup-sops";
  menu = mkApp "Interactive command launcher (fzf)" menu "menu";
  meow = mkApp "Homelab launcher + status CLI" meowPkg "meow";
}
