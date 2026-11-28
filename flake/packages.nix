{ inputs, self, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      packages = {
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
