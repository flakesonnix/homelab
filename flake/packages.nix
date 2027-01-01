{ inputs, self, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      packages = {
        dwl-scroll = inputs.meowscroll.packages.${pkgs.system}.dwl-scroll;
        st-wayland = self.nixosConfigurations.p53.config.lucy.dwlScroll.terminalPackage;
        lucy-ca = pkgs.callPackage ../pkgs/lucy-ca { };
        meow = pkgs.callPackage ../pkgs/meow { };
        ff-bb-overlay = pkgs.callPackage ../pkgs/ff-bb-firmware { };
        # Cachix Deploy spec: agent name -> NixOS toplevel store path.
        cachix-deploy = pkgs.writeText "cachix-deploy.json" (
          builtins.toJSON {
            agents = {
              p53 = self.nixosConfigurations.p53.config.system.build.toplevel.outPath;
              mireo = self.nixosConfigurations.mireo.config.system.build.toplevel.outPath;
            };
          }
        );
        lucy-ca-deb = pkgs.callPackage ../pkgs/lucy-ca/deb.nix { };
        lucy-ca-rpm = pkgs.callPackage ../pkgs/lucy-ca/rpm.nix { };
        lucy-ca-apt-repo = pkgs.callPackage ../pkgs/lucy-ca/apt-repo.nix { };
        uptime-kuma-api2 = inputs.nixhearth.packages.${pkgs.system}.uptime-kuma-api2;
        pxe-desktop-boot = import ../hosts/pxe-desktop/boot.nix {
          inherit pkgs;
          inherit (inputs) nixpkgs;
        };
      };
    };
}
