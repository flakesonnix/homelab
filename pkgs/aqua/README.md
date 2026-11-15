# Aqua — floating labwc desktop

macOS-inspired floating Wayland session built on labwc, wired as an opt-in
NixOS module. It is deliberately independent of every other session in this
repo (GDM sessions, dwl-scroll, EWM, …): importing/enabling Aqua adds one
session entry and its own services without replacing existing session settings.
Shared prerequisites (polkit/PAM, portals, file services, fonts and packages)
are enabled system-wide; Aqua's appearance and shell processes are session-local.

## Layout

| Path | Purpose |
| --- | --- |
| `pkgs/aqua/` | Rendered, immutable session assets (`aqua-desktop` package) |
| `pkgs/aqua/settings.nix` | Typed settings: workspaces, font, keybindings, windowRules, dock, idle |
| `pkgs/aqua/rc.nix` | labwc `rc.xml` generator |
| `pkgs/aqua/commands.nix` | `aqua-control` helper app (launcher/terminal/…/screenshots) |
| `pkgs/aqua/themerc` | labwc colors, buttons and shadows (`share/themes/Aqua/labwc/`) |
| `pkgs/aqua/*.{css,svg}` | Waybar/dock/swaync styles and the wallpaper |
| `modules/nixos/aqua.nix` | Session entry, environment, portals, shared packages |
| `modules/nixos/aqua/services.nix` | `aqua-session.target` + per-component user services |
| `profiles/aqua.nix` | Host opt-in profile (sets `lucy.aqua.enable`) |
| `tests/aqua.nix` | Eval assertions + script/config checks (`aqua-module` check) |
| `tests/aqua-headless.nix`, `tests/aqua-smoke.py` | Real compositor/client smoke test on a private headless output and D-Bus |

Everything is generated into a single store package; `AQUA_CONFIG_DIR` points
at it at runtime. Users override only the compositor config by placing files in
`~/.config/aqua/labwc/` (or `$XDG_CONFIG_HOME/aqua/labwc`, passed via `-C`). This
replaces, rather than merges, the compositor config directory: copy `rc.xml`
and `menu.xml` from `$AQUA_CONFIG_DIR/labwc/` first. Other components keep their
store defaults.

## Components

- **labwc 0.20** — compositor; server-side decorations, `ext-workspace-v1`
  (drives the Waybar workspace module)
- **SFWBar** — layer-shell dock (bottom, auto-hide)
- **Waybar** — top bar (`ext/workspaces`, `wlr/taskbar`, tray, clock, battery…)
- **SwayNC** — notifications + control center (`aqua-notifications`)
- **fuzzel** — launcher / dmenu frontend for `aqua-control`
- **swaylock + swayidle** — lock (`aqua-lock`, Type=notify via `--ready-fd`) and idle actions
- **cliphist** — clipboard history, per-session DB under `$XDG_RUNTIME_DIR`
- **grim/slurp, wlopm, wl-clipboard** — screenshots, display power, copy/paste
- **polkit-gnome** — authentication agent
- **Thunar (+ gvfs/tumbler/udisks2/upower)** — file manager
- **Alacritty** — terminal, Aqua-only TOML config (Iosevka, graphite palette)
- **pwvucontrol, nm-applet, blueman, wdisplays** — settings dialogs

## Enabling

```nix
imports = [ ../../profiles/aqua.nix ];   # hosts/<host>/configuration.nix
```

or, when the module aggregator is imported: `lucy.aqua.enable = true;`.
The profile is already imported on p53. Rebuild normally, then select **Aqua**
in GDM's session chooser before login. Do not run the session wrapper inside
another desktop: it rejects nested launches to protect that desktop's services.

The session appears in the login manager as *Aqua* (`providedSessions =
[ "aqua" ]`). Nothing selects it as default; `defaultSession` stays `null`.
Tuning is via `lucy.aqua.settings` (defaults shown in `pkgs/aqua/settings.nix`).

## Shortcuts (dwl-scroll-compatible defaults)

The modifier and combinations follow p53's current dwl-scroll keymap (Super).
Tests compare them against that effective configuration; dwl itself is unchanged.

| Keys | Action |
| --- | --- |
| `Super+d` | Launcher (fuzzel) |
| `Super+Return` | Terminal |
| `Super+e` | Files (Thunar) |
| `Super+w` / `Alt+F4` | Close window |
| `Alt+Tab` / `Alt+Shift+Tab` | Next/previous window |
| `Super+←/→/↑/↓` or `Super+h/l/k/j` | Previous/next window (floating approximation; not spatial column focus) |
| Add `Ctrl` to those directions | Move floating window by 40 px (instead of rearranging columns) |
| Add `Shift` to those directions | Focus output in that direction |
| Add `Ctrl+Shift` to those directions | Move window to output in that direction |
| `Super+f` | Maximize/restore |
| `Super+Shift+f` | Fullscreen/restore |
| `Super+v` | Restore floating geometry from a snap/maximize (`UnSnap`) |
| `Super+-` / `Super+=` | Shrink/grow width by 100 px (rather than 10% column width) |
| `Super+Tab` | Previous workspace |
| `Super+c` | Center window |
| `Super+1..9` | Go to workspace (nine by default) |
| `Super+Ctrl+1..9` or `Super+Shift+1..9` | Send window to workspace without following |
| `Super+PgUp/PgDn` | Previous/next workspace |
| `Super+Ctrl+Esc` | Lock |
| `Super+Shift+a` | Audio settings (pwvucontrol) |
| `Super+n` | Notification center |
| `Super+Shift+v` | Clipboard history (Aqua addition; avoids dwl's `Super+v`) |
| `Super+,` | Settings menu |
| `Super+Shift+e` / `Super+Ctrl+Delete` | Log out |
| `Super+Ctrl+r` | Reload labwc config |
| `Alt+Space` | Window (client) menu |
| `Print` / `Super+Shift+s` | Screenshot selection |
| `Ctrl+Print` / `Super+Ctrl+Shift+s` | Screenshot whole screen |
| `Super+Shift+p` | Toggle display power |
| Volume / brightness keys | 10% steps, like dwl |
| Media keys | Play/pause, stop, previous, next |

`Super+e` (files), `Super+m` (minimize), `Super+c` (center), `Super+n`
(notifications), `Super+,` (settings), `Super+Ctrl+r` (reload) and
`Super+PgUp/PgDn` (workspaces) are Aqua-only additions. The session menu remains
available through the topbar and desktop menu. `Super+left/right drag` moves/
resizes windows; `Super+middle click` restores floating geometry.

labwc is a floating compositor, not dwl-scroll: there is no 1:1 equivalent of
column split/merge/transfer, insertion modes, width presets, layout switching
or showing all tags at once. The dwl combinations for these operations
(`Super+period`, `Super+r`, `Super+0`, `Super+Alt+…`) stay unbound rather than
triggering unrelated actions. Directional focus cycles previous/next instead
of selecting a spatial neighbor, and workspace selection is global across
outputs rather than dwl's per-output tag views.

Right-click the desktop for the root menu. Extra keys go into
`lucy.aqua.settings.keybindings` (labwc key name → XML actions).

## Desktop environment identifiers

- `XDG_CURRENT_DESKTOP` / `XDG_SESSION_DESKTOP` / `DesktopNames`: `aqua`
- Portal config section: `xdg.portal.config.aqua` (default `gtk`, screencast/screenshot `wlr`)
- dconf profile: `user-db:aqua`, store defaults, then `user-db:user` —
  only `org.gnome.desktop.interface` keys are overridden for Aqua sessions.

## Limitations

- No display-layout daemon (kanshi/wdisplays profile persistence): outputs use
  labwc defaults; use `wdisplays` per session.
- Dock pins beyond the defaults are set via `settings.dock.extraPins`.
- Clipboard history is per-session (`$XDG_RUNTIME_DIR/aqua/clipboard.db`),
  removed when `aqua-clipboard.service` stops; restarting that service clears it.
- GTK uses adw-gtk3-dark; Qt 6 uses qgnomeplatform. This does not guarantee a
  matching appearance for Qt 5, sandboxed apps or apps with their own themes.
- Waybar is GTK3; its styling in `shell.css` follows waybar's own class names.
- Aqua does not touch Home Manager: user theming (stylix) stays in charge of
  the cursor theme and per-user GTK/font defaults outside the dconf keys above.

## Validation

```sh
nix build .#checks.x86_64-linux.aqua-module .#checks.x86_64-linux.aqua-headless --no-link
nix eval --raw .#nixosConfigurations.p53.config.system.build.toplevel.drvPath
```

The headless check launches labwc directly, never the session wrapper or the
user's systemd services. It checks real client startup, wallpaper rendering,
theme discovery, launcher and close binding. Dock auto-hide is disabled there;
Waybar's hardware/system-bus modules (network/audio/Bluetooth/battery) are excluded
because those backends are absent in the sandbox. Its output contains logs and a
synthetic screenshot. GDM login, hardware, suspend/PAM unlocking and real
screencasting still require a manual Aqua login test.
