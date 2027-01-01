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
      # mireo activation restarts networkd + several microVMs and must
      # outlast the 30s default confirmation window by a wide margin;
      # the 2027-01-01 deploy timed out there (activation wedged on an
      # unbounded Mullvad API curl) and double-rolled-back 242->240
      # because BOTH the main revoke and the target-side activate-rs
      # auto-rollback flipped the profile. One rollback owner only:
      # the main deploy's revoke (autoRollback=false here).
      confirmTimeout = 240;
      activationTimeout = 900;
      autoRollback = false;
      profiles.system = {
        user = "root";
        path = activateNixosWithNixPath self.nixosConfigurations.mireo;
      };
    };
  };
}
