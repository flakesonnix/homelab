{ inputs, self, ... }:
{
  perSystem =
    { pkgs, system, ... }:
    let
      dotfilesLib = import (inputs.nixweave.outPath + "/lib/default.nix") pkgs;
      formatting = import (inputs.nixweave.outPath + "/lib/formatting.nix") { inherit pkgs; };
      frameworkChecks =
        (import (inputs.nixweave.outPath + "/lib/framework/flake/checks.nix") {
          inherit self pkgs;
          p53-config = self.nixosConfigurations.p53;
        }).checks;
      deployChecks = inputs.deploy-rs.lib.${system}.deployChecks self.deploy;
      dotfilesChecks =
        import ../tests {
          inherit pkgs self dotfilesLib;
          inherit (pkgs) lib;
          inherit (inputs)
            microvm
            nixweave
            meowscroll
            nixhearth
            ;
        }
        // {
          formatting = formatting.check self;
          flatpak = import ../tests/flatpak.nix { inherit pkgs self; };
          firefox-theme = import ../tests/firefox-theme.nix { inherit pkgs self; };
          repository = import ../tests/repository.nix {
            inherit pkgs self;
            inherit (inputs) nixweave;
          };
          p53-pxe = import ../tests/p53-pxe.nix {
            inherit pkgs self;
            inherit (pkgs) lib;
          };
          mireo-network = import ../tests/mireo-network.nix {
            inherit pkgs self;
            inherit (pkgs) lib;
          };
          netwatch = import ../tests/netwatch.nix {
            inherit pkgs self;
            inherit (pkgs) lib;
          };
          phone = import ../tests/phone.nix {
            inherit pkgs self;
            inherit (pkgs) lib;
          };
        };
      dwlScroll = inputs.meowscroll.packages.${system}.dwl-scroll;
      dwlScrollChecks = {
        dwl-scroll = dwlScroll;
        st-wayland = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        st-wayland-headless = import ../tests/st-wayland.nix {
          inherit pkgs;
          inherit (inputs) meowscroll;
          terminal = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        };
        dwl-scroll-no-xwayland = dwlScroll.override { enableXWayland = false; };
        dwl-scroll-module = import ../tests/dwl-scroll.nix {
          inherit pkgs self;
          inherit (inputs) meowscroll;
        };
        dwl-scroll-visualizer = import ../tests/dwl-scroll-visualizer.nix {
          inherit pkgs;
          inherit (inputs) meowscroll;
        };
        dwl-scroll-headless = import ../tests/dwl-scroll-headless.nix {
          inherit pkgs;
          inherit (inputs) meowscroll;
          package = dwlScroll;
        };
        dwl-scroll-settings = import ../tests/dwl-scroll-settings.nix {
          inherit pkgs;
          inherit (pkgs) lib;
          inherit (inputs) meowscroll;
        };
      };
      # `nix flake check` == CI bundle surface (framework + deploy
      # checks included; they used to be bundle-only, so a plain
      # flake check silently skipped them).
      allChecks = frameworkChecks // deployChecks // dotfilesChecks // dwlScrollChecks;
    in
    {
      checks = allChecks;

      packages.full-ci-checks = dotfilesLib.ciScripts.mkCiCheckBundle {
        checks = allChecks;
      };
    };
}
