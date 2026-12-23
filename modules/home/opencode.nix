{
  lib,
  config,
  ...
}:
let
  cfg = config.programs.opencode;
  isOpenCode2 = cfg.package == null || lib.versionAtLeast (lib.getVersion cfg.package) "2.0.0";
  pathExports = ''
    export PATH="${config.home.homeDirectory}/.opencode/bin:$PATH"
    export PATH="$(npm prefix -g)/bin:$PATH"
  '';
in
{
  # Stays HM, no faithful wrappers conversion: this module customizes no
  # package flags/env/runtimeInputs, so wrapPackage pkgs.opencode would be
  # a no-op exec shim. HM programs.opencode owns settings -> xdg json +
  # OPENCODE_CLI_CONFIG_CONTENT + validation, and the bash/zsh PATH exports
  # must live in shell init (wrapper env is per-process only). Upstream
  # wrappers has no opencode module.
  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        programs.bash.initExtra = pathExports;
        programs.zsh.initContent = pathExports;
      }
      (lib.mkIf (isOpenCode2 && config.stylix.enable && config.stylix.targets.opencode.enable) {
        programs.opencode = {
          # The pinned Stylix target still selects its palette through V1's
          # tui.theme. Keep the generated theme, but select it through V2's CLI.
          tui = lib.mkForce { };
          cli.theme.name = lib.mkDefault "stylix";

          # V2 owns cli.json. Use the generated inline overlay rather than
          # replacing an existing app-owned file or losing other UI settings.
          mutableSettings = lib.mkDefault true;
          validateFiles.cli = lib.mkDefault (
            cfg.package != null && (cfg.package.passthru.jsonschema.cli or null) != null
          );
        };
      })
    ]
  );
}
