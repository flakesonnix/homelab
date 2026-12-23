{
  pkgs,
  lib,
  self,
}:
let
  homeCfg = self.nixosConfigurations.p53.config.homeEnv.lucy;
  # ~/.ssh/config is installed by copy (not symlink) with 0600 permissions:
  # OpenSSH rejects a config symlinked into /nix/store (owned by
  # nobody:nogroup, 444), so homeEnv copies it and chmods the copy.
  sshConfig = homeCfg.files.".ssh/config";
in
assert lib.assertMsg (sshConfig.mode == "copy") "ssh config must be installed by copy, not symlink";
assert lib.assertMsg (
  sshConfig.permissions == "0600"
) "ssh config must be installed with 0600 permissions";
pkgs.runCommand "ssh-activation"
  {
    nativeBuildInputs = [ pkgs.openssh ];
  }
  ''
    export HOME="$TMPDIR/home"

    # Mirror homeEnv's copy-mode install: copy to a tmp file, chmod it to
    # the declared permissions, then move it into place. A stale regular
    # file at the target is backed up by the installer; here we just start
    # from a stale config to prove the copy replaces it.
    installSshConfig() {
      mkdir -p "$HOME/.ssh"
      cp "${sshConfig.source}" "$HOME/.ssh/config.home-env-tmp"
      chmod ${sshConfig.permissions} "$HOME/.ssh/config.home-env-tmp"
      mv "$HOME/.ssh/config.home-env-tmp" "$HOME/.ssh/config"
    }

    printf 'Host stale\n  HostName stale.example\n' > "$TMPDIR/stale-config"
    mkdir -p "$HOME/.ssh"
    cp "$TMPDIR/stale-config" "$HOME/.ssh/config"

    installSshConfig
    test ! -L "$HOME/.ssh/config"
    test "$(stat -c %a "$HOME/.ssh/config")" = 600
    cmp "$HOME/.ssh/config" "${sshConfig.source}"
    test ! -e "$HOME/.ssh/config.home-env-tmp"
    ssh -G -F "$HOME/.ssh/config" fixture >/dev/null

    # Re-installing over the managed file is idempotent.
    installSshConfig
    test ! -L "$HOME/.ssh/config"
    test "$(stat -c %a "$HOME/.ssh/config")" = 600
    cmp "$HOME/.ssh/config" "${sshConfig.source}"
    test ! -e "$HOME/.ssh/config.home-env-tmp"
    touch "$out"
  ''
