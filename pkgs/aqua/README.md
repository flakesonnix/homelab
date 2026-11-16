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
| `pkgs/aqua/session-path.sh` | Restore login/user-profile executable lookup inside Aqua services |
| `pkgs/aqua/windows.{c,nix}`, `switcher.css` | App operations, MRU switcher and window overview (`aqua-windows`); no PID killing |
| `pkgs/aqua/sfwbar-fallback-icon.patch` | Aqua-only dock fixes: task sizing, fallback icons, multi-window clicks and safe popup handling |
| `pkgs/aqua/theme.nix` | Store-built red/yellow/green SVG titlebar buttons |
| `pkgs/aqua/themerc` | labwc colors, buttons and shadows (`share/themes/Aqua/labwc/`) |
| `pkgs/aqua/*.{css,svg}` | Waybar/dock/swaync styles and the wallpaper |
| `modules/nixos/aqua.nix` | Session entry, environment, portals, shared packages |
| `modules/nixos/aqua/services.nix` | `aqua-session.target` + per-component user services |
| `profiles/aqua.nix` | Host opt-in profile (sets `lucy.aqua.enable`) |
| `tests/aqua.nix` | Eval assertions + script/config checks (`aqua-module` check) |
| `tests/aqua-headless.nix`, `tests/aqua-smoke.py` | Real compositor/client smoke test on a private headless output and D-Bus |
| `tests/aqua-pointer.c` | Persistent virtual pointer for real dock/menu interaction tests |

Everything is generated into a single store package; `AQUA_CONFIG_DIR` points
at it at runtime. Users override only the compositor config by placing files in
`~/.config/aqua/labwc/` (or `$XDG_CONFIG_HOME/aqua/labwc`, passed via `-C`). This
replaces, rather than merges, the compositor config directory: copy `rc.xml`
and `menu.xml` from `$AQUA_CONFIG_DIR/labwc/` first. Other components keep their
store defaults.

## Components

- **labwc 0.20** — compositor; server-side decorations and workspaces
- **SFWBar** — floating bottom dock, visible by default; optional auto-hide
- **aqua-windows** — GTK3/layer-shell app switcher and window overview, app-aware close/hide/focus operations
- **Waybar** — top bar (active app at left, status icons and clock at right)
- **SwayNC** — notifications + control center (`aqua-notifications`)
- **fuzzel** — launcher / dmenu frontend for `aqua-control`
- **swaylock + swayidle** — lock (`aqua-lock`, Type=notify via `--ready-fd`) and idle actions
- **cliphist** — clipboard history, per-session DB under `$XDG_RUNTIME_DIR`
- **grim/slurp, wlopm, wl-clipboard** — screenshots, display power, copy/paste
- **polkit-gnome** — authentication agent
- **Thunar (+ gvfs/tumbler/udisks2/upower)** — file manager
- **Alacritty** — terminal, Aqua-only TOML config (Iosevka, graphite palette)
- **pwvucontrol, nm-applet, blueman, wdisplays** — settings dialogs
- **WhiteSur** GTK/icons — Aqua-only appearance; the `Aqua` icon theme inherits
  WhiteSur-dark, Adwaita and hicolor for missing standard icons
- **Inter, Iosevka, Symbols Nerd Font Mono, Noto Color Emoji** — shipped fonts,
  resolved through an Aqua-local fontconfig cache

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

## macOS-style operation

**Super acts as Cmd for desktop shortcuts.** This replaces Aqua's previous
dwl-compatible keymap; dwl's configuration is not changed.

| Keys | Action |
| --- | --- |
| `Cmd+Space` | Spotlight-style application search (fuzzel) |
| `Cmd+Tab` / `Cmd+Shift+Tab` | MRU app switcher; hold Cmd to choose, release to activate |
| ``Cmd+` `` / ``Cmd+Shift+` `` | Next/previous window of the current app |
| `Cmd+w` | Close focused window (or selected window in the overview/switcher) |
| `Cmd+q` | Request closing the focused/selected app's windows |
| `Cmd+h` / `Cmd+Option+h` | Hide current app / hide other apps (minimize their windows) |
| `Cmd+m` | Minimize the focused/selected window |
| `Ctrl+Cmd+f` | Enter/leave fullscreen for the focused/selected window |
| `Ctrl+Left/Right` | Previous/next workspace (Spaces approximation; four by default) |
| `Ctrl+1..4` | Go directly to a configured workspace |
| `Ctrl+Up` | Window overview with icons and titles, including minimized windows |
| `Cmd+F3` | Show/restore desktop |
| `Ctrl+Cmd+q` | Lock screen |
| `Shift+Cmd+q` | Session menu (explicit logout/sleep/power choices) |
| `Shift+Cmd+3` / `Shift+Cmd+4` | Save full-screen / selection screenshot |
| Add `Ctrl` to screenshot keys | Copy screenshot to clipboard instead of saving |
| Volume / brightness / media keys | Volume, backlight, play/pause/stop/skip |

Here **Option means Alt**, and `` ` `` is the XKB `grave` key; override it via
`settings.keybindings` if the physical keyboard layout differs. Additional
convenience bindings are `Cmd+Return` for the terminal, `Option+Cmd+Space` for
files, `Option+Cmd+,` for system settings and `Alt+Space` for the window menu.
`Cmd+,` is deliberately not intercepted: it belongs to application preferences.

On labwc's server-side titlebars the left buttons are **red: close window**, **yellow: minimize**,
**green: fullscreen**. Alt-click green maximizes instead; double-clicking the
titlebar also maximizes. GTK client decorations follow the same left-button
preference when the app honors GNOME settings. The titlebar colors and icons
are Aqua assets; GTK and application icons use WhiteSur.

The top-left Aqua symbol opens a real system menu. The active app name and its
arrow open Hide/Hide Others/Close App Windows. This is one bounded label, not a
taskbar of invisible buttons; a read-only Wayland event stream updates it without
polling or repeatedly spawning processes. No nonfunctional File/Edit/View
menus are drawn. The floating dock groups running windows by app ID with hover
popups; its pinned launchers remain separate from those groups. Default Files,
Browser and Terminal launchers raise an existing matching app first, starting it
only when no window exists. `Cmd+Return` deliberately opens a new terminal.
Extra pins run their configured commands unchanged. Icon-only tasks keep their
minimum width, and unknown apps get a generic dock icon instead of an invisible
task; these SFWBar fixes are local to Aqua. Clicking a running group also works
when it contains multiple windows. Right-click opens Show/Minimize/Toggle
Maximize/Close Window rather than immediately closing a window. These actions
target a member of that group, never an unrelated focused app. The context menu
is pointer-oriented; use `Alt+Space` for the compositor's keyboard window menu.

The dock stays visible by default and reserves bottom work area so maximized
windows do not cover it. Set `lucy.aqua.settings.dock.hideDelay = 700;` to opt into
auto-hide (milliseconds); an auto-hiding dock does not reserve permanent space.

The app switcher remembers most-recently-used app/window order for this session.
While Cmd is held, the order stays fixed: Tab/Shift+Tab or arrow keys move the
selection; releasing Cmd activates it. Enter or a click also activates; Esc
cancels. `Ctrl+Up` lists individual windows in the same recency order; use arrow
keys, Tab/Shift+Tab, Enter or a click. Overflow scrolls to the selected card.
`Cmd+W/Q/M` and `Ctrl+Cmd+F` operate on the selection while either overlay is
open, not on a background window. Minimizing/fullscreening ends the overview.
Hiding an app also ends the switcher, so releasing Cmd cannot immediately undo
the hide. Closing a window removes its card without a stale-handle dereference.
App switching restores windows hidden by Aqua, preferring a visible or
Aqua-hidden representative over manually minimized siblings. Those siblings
stay minimized; an individually selected overview window (or an app with only
manually minimized windows) can still be restored.

App operations use `wlr-foreign-toplevel-management`, not shell-parsed window
titles, PIDs or signals. `Cmd+q` sends normal close requests so clients can ask
about unsaved changes; background processes may remain running. Apps without
an app ID are treated as individual windows, never grouped together.

`aqua-windows.service` runs only under `aqua-session.target`, restarts on failure
and reports readiness after its private control socket is listening. Commands
use bounded GVariant messages at `$XDG_RUNTIME_DIR/aqua-windows/control.sock`
(directory `0700`, socket `0600`, single-instance lock). Focus history exists
only in memory and is lost on service restart; titles/keystrokes are not logged.
The modifier observer receives keys only while its own overlay has focus.
If the service is unavailable, ordinary close/hide/focus operations and basic
app cycling fall back to a direct Wayland connection; the overlay/MRU history
are unavailable until it restarts. Diagnose it with
`systemctl --user status aqua-windows.service` and
`journalctl --user -u aqua-windows.service`.

## Fonts and icons

The login wrapper also exports `AQUA_SESSION_PATH`, a copy of that session's
`PATH`, and only this explicit variable is imported into the user manager.
`session-path.sh` restores it inside every Aqua service, while preserving
systemd's base executable paths. Older sessions fall back to the standard Nix
user/system profile bins. This is necessary even for read-only app-name/icon
lookup: GDesktopAppInfo rejects a desktop entry such as `Exec=firefox` when the
service cannot find `firefox`, although the desktop file exists. It also lets
launcher actions find user-installed programs. No unrelated environment
variables, shell startup files or credentials are imported.

`FONTCONFIG_FILE=$AQUA_CONFIG_DIR/fonts.conf` is exported to labwc, applications,
D-Bus and Aqua's user services. It includes the shipped UI/symbol/emoji fonts,
keeps system font rules and uses `$XDG_CACHE_HOME/aqua/fontconfig` (normally
`~/.cache/aqua/fontconfig`) instead of reusing stale profile-font caches. It does
not delete caches, rewrite Home Manager files or change another desktop's font
configuration. Existing applications need a fresh Aqua login after rebuilding
to pick up the new environment.

The session's data paths include WhiteSur, Adwaita and hicolor explicitly. The
switcher resolves desktop IDs case-insensitively and honors `StartupWMClass`;
broken/missing app icons fall back to a loadable generic icon. App grouping still
uses the compositor's exact app IDs, not desktop-file guesses. Custom themes,
sandboxed applications and app-owned decorations can still differ.

Inside Aqua, check font resolution with `fc-match -f '%{file}\n' Inter` and
look for font/icon diagnostics with
`journalctl --user -b -u aqua-bar -u aqua-dock -u aqua-windows`.

Right-click the desktop for the root menu. Extra keys go into
`lucy.aqua.settings.keybindings` (labwc key name → XML actions).

## Desktop environment identifiers

- `XDG_CURRENT_DESKTOP` / `XDG_SESSION_DESKTOP` / `DesktopNames`: `aqua`
- Portal config section: `xdg.portal.config.aqua` (default `gtk`, screencast/screenshot `wlr`)
- dconf profile: `user-db:aqua`, store defaults, then `user-db:user` —
  only the interface appearance and window-button-layout keys are overridden
  for Aqua sessions.

## Limitations

- **This is not macOS 1:1.** No universal global app menu, Mission Control,
  native Finder, Dock magnification, compositor blur, macOS app lifecycle or
  automatic fullscreen Spaces. Workspaces span all outputs.
- The overview shows icons/titles, not live window thumbnails or workspace
  previews. Windowless/background apps are not tracked. App IDs are supplied by
  clients, not a security boundary; aliases may form separate groups. After a
  service restart, older windows have no historical recency until focused again.
- Super is not globally remapped to Ctrl. Alacritty has Aqua-local Cmd+C/V
  copy/paste bindings; other Linux apps retain their own shortcuts (usually
  Ctrl+C/V). Copy/paste/find/new and Cmd+comma are not stolen by the compositor.
- No display-layout daemon (kanshi/wdisplays profile persistence): outputs use
  labwc defaults; use `wdisplays` per session.
- Dock pins beyond the defaults are set via `settings.dock.extraPins`.
- The overlay uses the primary/first monitor; it is not automatically placed on
  the focused window's output. Very large running-app groups can outgrow the
  dock; use the scrollable switcher/overview in that case.
- Clipboard history is per-session (`$XDG_RUNTIME_DIR/aqua/clipboard.db`),
  removed when `aqua-clipboard.service` stops; restarting that service clears it.
- GTK uses WhiteSur-Dark; Qt 6 uses qgnomeplatform. This does not guarantee a
  matching appearance for Qt 5, libadwaita, sandboxed apps or apps with their
  own themes/decorations. Apple fonts and proprietary assets are not installed.
- Client-owned titlebars (for example Firefox's tabs-in-titlebar UI) are not
  labwc decorations. Aqua does not overwrite Firefox profile preferences or add
  a duplicate server titlebar to an already client-decorated browser.
- Waybar is GTK3; its styling in `shell.css` follows waybar's own class names.
- Aqua does not touch Home Manager: user theming (stylix) stays in charge of
  the cursor theme and per-user GTK/font defaults outside Aqua's session-local
  fontconfig environment and the dconf keys above.

## Validation

```sh
nix build .#checks.x86_64-linux.aqua-module .#checks.x86_64-linux.aqua-headless --no-link
nix eval --raw .#nixosConfigurations.p53.config.system.build.toplevel.drvPath
```

The headless check launches labwc directly, never the session wrapper or the
user's systemd services. It checks real client startup, wallpaper rendering,
theme discovery, launcher, MRU switching with held Cmd/release, overview selection
and cancellation, selected-window close/minimize/fullscreen actions, dock
run-or-raise, actual pointer clicks on multi-window groups and their context
menus, grouped hiding, private IPC validation, stale-socket restart and native
fallback. It resolves the real packaged fonts and verifies a rendered app icon
whose desktop filename differs from its `StartupWMClass`. Shell clients run with
a deliberately minimal systemd-style PATH, restored through the same shipped
prelude as the real units; desktop metadata uses an unqualified Exec command.
The test also double-clicks a titlebar to maximize and checks reserved dock space.
Dock auto-hide is disabled there; Waybar's hardware/system-bus modules
(network/audio/Bluetooth/battery) are excluded
because those backends are absent in the sandbox. Its output contains logs and
synthetic desktop/switcher/overview screenshots. GDM login, multiple real outputs,
hardware, suspend/PAM unlocking and real screencasting still require a manual
Aqua login test.
