{ inputs, self, ... }:
let
  # nixos-rebuild-ng's reexec needs nixos-config in NIX_PATH on flake-only
  # systems. Keep the stub until nix-settings.nix propagates through a reboot.
  activateNixosWithNixPath =
    nixosConfig:
    let
      stub = inputs.nixpkgs.legacyPackages.x86_64-linux.writeText "nixos-config.nix" "{ ... }: { }";
      nixPathEnv = "NIX_PATH=nixpkgs=flake:nixpkgs:nixos-config=${stub}";
    in
    (
      inputs.deploy-rs.lib.x86_64-linux.activate.custom
      // {
        dryActivate = "${nixPathEnv} $PROFILE/bin/switch-to-configuration dry-activate";
        boot = "${nixPathEnv} $PROFILE/bin/switch-to-configuration boot";
      }
    )
      nixosConfig.config.system.build.toplevel
      "${nixPathEnv} $PROFILE/bin/switch-to-configuration switch";
in
{
  flake.deploy.nodes = {
    p53 = {
      hostname = "localhost";
      sshUser = "root";
      profiles.system = {
        user = "root";
        path = activateNixosWithNixPath self.nixosConfigurations.p53;
      };
    };
    mireo = {
      hostname = "10.8.0.1";
      sshUser = "root";
      # Build on the target using its substituters, not a local closure copy.
      remoteBuild = true;
      profiles.system = {
        user = "root";
        path = activateNixosWithNixPath self.nixosConfigurations.mireo;
      };
    };
  };
}
