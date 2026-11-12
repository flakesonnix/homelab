{ inputs, self, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      nixfleetPkgs = import ../nixfleet { inherit pkgs; };
    in
    {
      packages = {
        nixfleet-api = nixfleetPkgs.api;
        nixfleet-agent = nixfleetPkgs.agent;
        nixfleet = nixfleetPkgs.cli;
        nixfleet-web = nixfleetPkgs.web;
        nixfleet-manifest = pkgs.writeText "manifest.json" self.nixfleetArtifacts.manifestJson;
        nixfleet-ui = pkgs.writeText "ui.json" self.nixfleetArtifacts.uiJson;
        dwl-scroll = pkgs.callPackage ../pkgs/dwl-scroll { };
        st-wayland = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        lucy-ca = pkgs.callPackage ../pkgs/lucy-ca { };
        pxe-desktop-boot = import ../hosts/pxe-desktop/boot.nix {
          inherit pkgs;
          inherit (inputs) nixpkgs;
        };
      };
    };
}
