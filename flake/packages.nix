{ inputs, self, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      packages = {
        dwl-scroll = pkgs.callPackage ../pkgs/dwl-scroll { };
        st-wayland = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        lucy-ca = pkgs.callPackage ../pkgs/lucy-ca { };
        uptime-kuma-api2 = pkgs.python3Packages.callPackage ../pkgs/uptime-kuma-api2 { };
        pxe-desktop-boot = import ../hosts/pxe-desktop/boot.nix {
          inherit pkgs;
          inherit (inputs) nixpkgs;
        };
      };
    };
}
