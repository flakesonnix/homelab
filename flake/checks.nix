{ inputs, self, ... }:
{
  perSystem =
    { pkgs, system, ... }:
    let
      dotfilesLib = import ../lib pkgs;
      formatting = import ../lib/formatting.nix { inherit pkgs; };
      nixfleetPkgs = import ../nixfleet { inherit pkgs; };
      # Framework template checks for components this repo doesn't ship stay
      # outside the aggregate CI bundle.
      frameworkChecks =
        builtins.removeAttrs
          (import ../lib/framework/flake/checks.nix {
            inherit self pkgs;
            p53-config = self.nixosConfigurations.p53;
          }).checks
          [ "webui-unit" ];
      deployChecks = inputs.deploy-rs.lib.${system}.deployChecks self.deploy;
      dotfilesChecks =
        import ../tests {
          inherit pkgs self;
          inherit (pkgs) lib;
          inherit (inputs) microvm;
        }
        // {
          formatting = formatting.check self;
          flatpak = import ../tests/flatpak.nix { inherit pkgs self; };
          repository = import ../tests/repository.nix { inherit pkgs self; };
        };
      dwlScroll = pkgs.callPackage ../pkgs/dwl-scroll { };
      dwlScrollChecks = {
        dwl-scroll = dwlScroll;
        st-wayland = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        st-wayland-headless = import ../tests/st-wayland.nix {
          inherit pkgs;
          terminal = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        };
        dwl-scroll-no-xwayland = dwlScroll.override { enableXWayland = false; };
        dwl-scroll-module = import ../tests/dwl-scroll.nix { inherit pkgs self; };
        dwl-scroll-visualizer = import ../tests/dwl-scroll-visualizer.nix { inherit pkgs; };
        dwl-scroll-headless = import ../tests/dwl-scroll-headless.nix {
          inherit pkgs;
          package = dwlScroll;
        };
        dwl-scroll-settings = import ../tests/dwl-scroll-settings.nix {
          inherit pkgs;
          inherit (pkgs) lib;
        };
      };
      aquaChecks = {
        aqua-module = import ../tests/aqua.nix { inherit pkgs self; };
        aqua-headless = import ../tests/aqua-headless.nix { inherit pkgs; };
      };
    in
    {
      checks =
        dotfilesChecks // dwlScrollChecks // aquaChecks // { nixfleet-tests = nixfleetPkgs.tests; };

      packages.full-ci-checks = dotfilesLib.ciScripts.mkCiCheckBundle {
        checks = frameworkChecks // deployChecks // dotfilesChecks // dwlScrollChecks // aquaChecks;
      };
    };
}
