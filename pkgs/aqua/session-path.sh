# Source after systemd has installed its minimal service PATH. GDesktopAppInfo
# rejects desktop files whose Exec command is not on PATH, even for icon/name
# lookup. Do not import the entire login environment into the user manager.
if [ -n "${AQUA_SESSION_PATH:-}" ]; then
  PATH="$AQUA_SESSION_PATH:$PATH"
else
  # Also works after a rebuild in an Aqua session started by an older wrapper.
  aqua_user="${USER:-$(id -un)}"
  PATH="$HOME/.nix-profile/bin:$HOME/.local/state/nix/profile/bin:/etc/profiles/per-user/$aqua_user/bin:/run/current-system/sw/bin:$PATH"
  unset aqua_user
fi
export PATH
