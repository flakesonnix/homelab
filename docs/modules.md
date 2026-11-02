# Modules

All custom modules live in `modules/`. `profiles/base.nix` imports the shared
`modules/nixos/default.nix` set; `flake.nix` and host configurations add optional
modules explicitly. Home Manager uses its own aggregator (listed below).
Importing an option-bearing module does not enable its feature.

---

## NixOS Modules (`modules/nixos/`)

### `lucy-ca.nix`

Installs the `lucy-ca` package and adds its public root certificate to the
system trust bundle, preserving the standard public roots. Imported by the
shared NixOS module set, every mireo microVM, and the PXE desktop installer.
Each activated host also exposes the public root at `/etc/ssl/certs/lucy-ca.crt`.
Firefox-enabled hosts also install the CA through the system-wide
`Certificates.Install` policy; Home Manager's Firefox package uses the same
store-backed certificate. No per-user certificate download is needed.

```sh
nix build .#lucy-ca
# Public certificate: result/share/ca-certificates/lucy-ca.crt
```

Other NixOS configurations can import `nixosModules.lucy-ca` from this flake.
Installing the package alone only provides the public certificate; the module
also enables OS and Firefox trust. Non-NixOS clients can import the exported
public certificate into their appropriate trust store.

This packages mireo's existing **Caddy Local Authority - 2026 ECC Root**;
it does not create or replace the issuer. The SHA-256 fingerprint is pinned to
`de8a1c7b92633abf93b0e242a01f083812cf8241f6ac75c9b4e124fbde66564d`.
Build checks validate the root and fingerprint. **Only `root.crt` is public**:
the private CA key stays on mireo, never in Git, the package, or the Nix store.
When rotating the CA, retrieve only the new public certificate over verified
SSH, verify its fingerprint, update the package and pin, and rebuild clients.
Do not remove an old trusted root until certificates using it have been replaced.

### `dwl-scroll.nix`

`lucy.dwlScroll.enable` adds an opt-in upstream dwl 0.9 scrolling session.
Disabled by default; preserves other compositors and the default session.
`package` supports a custom compiled C header; `extraSessionCommands` and
`startupCommands` configure session-local environment/startup helpers.
The session starts dwlb with Iosevka and feeds it dwl's status pipe (no IPC patch).
Session-scoped helpers provide battery/CPU/RAM/temperature icons,
an aligned top-right tray/clock overlay (date on hover), and nm-applet network controls.
Super+D opens the compositor's built-in, themed Wayland application launcher.
`settings.discordRpc` optionally publishes Discord Rich Presence over local IPC;
focused-app sharing is opt-in, window titles stay private, and locking clears it.
See [dwl-scroll](dwl-scroll.md) for architecture, configuration, keys and tests.

### `base.nix`

Options namespace: `lucy.base.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable base configuration |
| `isServer` | bool | false | Server mode: disables libvirtd, virt-manager, X11 forwarding |
| `timezone` | str | `"Europe/Berlin"` | System timezone |
| `locale` | str | `"en_US.UTF-8"` | Default locale (LC_* set to de_DE) |
| `sshKey` | str | required | SSH public key added to lucy + root authorized_keys |
| `sshKeyComment` | str | `"lucy@dotfiles"` | Comment appended to authorized key |
| `initrdSshPort` | int | 2222 | Port for initrd SSH unlock |

When enabled: OpenSSH (no password auth), sudo, libvirtd (non-server), firewall (TCP 22/24800, 5555-5585), initrd SSH with host key at `/etc/secrets/initrd/ssh_host_ed25519_key`, `trusted-users = ["root" "lucy"]`.

---

### `nvidia.nix`

Options namespace: `lucy.nvidia.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable NVIDIA config |
| `modesetting` | bool | true | Kernel modesetting |
| `legacy580` | bool | false | Use the 580 branch for Maxwell/Pascal/Volta GPUs |
| `prime` | bool | false | Enable PRIME offload (fine-grained power management) |
| `intelBusId` / `nvidiaBusId` | str or null | null | Both PCI IDs are needed to configure PRIME offload |

When enabled: `hardware.graphics` with 32-bit, proprietary production driver
(or `legacy_580` when selected), Nouveau blacklisting, NVIDIA initrd modules,
`NVreg_PreserveVideoMemoryAllocations=1`, `mem_sleep_default=s2idle`, logind
suspend/lid handling, and a `nvidia-loader` oneshot after `graphical.target`.
The loader skips mismatched running/built kernels. PRIME with both bus IDs adds
`nvidia-offload`. p53 selects legacy 580 for its Quadro M1000M.

---

### `nvidia-resume.nix`

No options. Fixes NVIDIA suspend/resume by writing ACPI quirks. Imported alongside `nvidia.nix` on hosts with NVIDIA GPUs.

---

### `niri.nix`

Options namespace: `niri.users`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `niri.users` | list of str | `[]` | Home Manager users that get Niri host integration |

When `niri.users` is non-empty: enables `programs.niri`. When `programs.niri.enable` is true: installs `xwayland-satellite`, configures `xdg-desktop-portal-gnome` restart policy, enables gvfs/udisks2, sets `NIXOS_OZONE_WL=1`, and configures greetd with tuigreet (remember session, user menu, asterisks).

---

### `gaming.nix`

Aggregate import. Pulls in:

- `gaming/common.nix` — baseline gaming config
- `gaming/steam.nix` — `lucy.gaming.steam.*`: Steam, GameMode, Gamescope, MangoHud
- `gaming/audio.nix` — audio tweaks for gaming
- `gaming/performance.nix` — `lucy.gaming.performance.*`: CPU governor, disable power profiles daemon; `lucy.gaming.gamescope.capSysNice`
- `gaming/sysctl.nix` — `lucy.gaming.sysctl.*`: network low-latency sysctl knobs
- `gaming/systemd.nix` — systemd unit tweaks

Activated via presets: `gaming-base` → `lucy.gaming.enable`, `gaming-steam` → steam/gamemode/gamescope/mangohud, `gaming-performance` → performance tuning.

---

### `sops.nix`

Options namespace: `lucy.secrets.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable sops-nix |
| `sopsFile` | path or null | null | Path to encrypted secrets YAML (required when enabled) |
| `ageKeyPath` | path | `/etc/sops/age/keys.txt` | Age private key path |

Thin wrapper around sops-nix that enforces `sopsFile != null` via assertion.



### `asterisk.nix`

A local SIP PBX using Asterisk PJSIP. Options namespace: `services.asteriskLocal.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable local Asterisk PBX |
| `transport.protocol` | enum (udp/tcp/tls) | `"udp"` | SIP transport |
| `transport.bind` | str | `"0.0.0.0"` | Bind address |
| `phones` | attrs of submodules | `{}` | Phone endpoint definitions |
| `phones.<name>.extension` | str | required | Dial plan extension number (must be unique) |
| `phones.<name>.password` | str or null | null | SIP password (plaintext, stored in Nix store) |
| `phones.<name>.passwordSecret` | str or null | null | sops-nix secret key for password |
| `phones.<name>.dialTimeout` | int | 20 | Ring timeout in seconds |
| `phones.<name>.maxContacts` | int | 1 | Max simultaneous registrations per AOR |
| `secrets.enable` | bool | false | Render configs via sops templates (keeps passwords out of store) |
| `secrets.owner` | str | `"asterisk"` | File owner for rendered configs |
| `secrets.group` | str | `"asterisk"` | File group |
| `secrets.mode` | str | `"0400"` | File permissions |
| `extraExtensions` | lines | `""` | Extra dialplan lines in `[from-internal]` |
| `openFirewall` | bool | false | Open 5060/udp + 10000-20000/udp |
| `liveReload` | bool | true | Reload on switch instead of restart (currently inert — restart manually) |
| `fax.enable` | bool | false | Inbound fax receive: spandsp package + `udptl.conf` (T.38) + `[fax-in]` context |
| `fax.inboxDir` | str or null | null | Runtime dir for received TIFF+PDF+`.txt` (required; NFS-safe, no chown) |
| `faxSend.enable` | bool | false | Outbound poller: `<number>__<name>.pdf` → G3 TIFF → call file (SendFAX, 2 retries) |
| `faxSend.outboxDir` / `.queuedDir` | str or null | null | Spool in / queued out (PDF+TIFF); both required |
| `faxSend.trunk` / `.registrar` | str | `"easybell"` / `"voip.easybell.de"` | PJSIP endpoint + registrar for outbound fax (three-part dial, like voice) |
| `faxSend.callerId` | str or null | null | CallerID number for outbound faxes (the fax DID) |

Generates `pjsip.conf` and `extensions.conf` from phone attrs. Built-in extension 100 plays `hello-world` (connectivity test). Feature codes: `*1` record, `*2` blind transfer, `*3` attended transfer, `#72` park, `#74` retrieve, `*0` disconnect.

**Security note:** Use `passwordSecret` + `secrets.enable` for production. Plaintext passwords via `password` end up in `/nix/store`.

---

### `voip.nix` (Phase 2 — live PJSIP trunk rendering)

Generic VoIP/SIP client abstraction on top of the Asterisk PJSIP stack. Options namespace: `services.voip.*`. Enabled on `mireo` alongside `asterisk.nix`, with Eventphone voice/fax clients in `data/hosts/mireo/services.nix`; the Easybell client remains commented out. `p53` does not host the PBX. Trunk layout follows Easybell's official Asterisk-22 guide (`easybell.de/hilfe "Asterisk Telefonanlagen"`, Sep 2026).

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable validation, `/etc/voip` descriptors, check + render services |
| `providers` | attrs of submodules | `{easybell, eventphone}` | Provider presets: `registrar`, `port` (5060), `transport` (udp), `outboundProxy` (null = registrar), `expires` (1800), `retryInterval` (60), `mediaEncryption` (false = SDES-SRTP for TLS), `note` |
| `providers.easybell.registrar` | str | `"voip.easybell.de"` | SIP-Trunk/VoIP registrar (Cloud PBX: `pbx.easybell.de`, legacy: `sip.easybell.de`) |
| `providers.eventphone.registrar` | str | `"hg.eventphone.de"` | EPVPN (permanent community SIP, no dial-out; IPv4-only, `hg64` dual / `hg6` v6; creds from Guru3 EPVPN event; `voip.eventphone.de` is the separate temporary-events system) |
| `clients.<name>.provider` | str | `"easybell"` | Key into `providers` |
| `clients.<name>.username` | str or null | null | SIP auth username (required when enabled) |
| `clients.<name>.passwordFile` | str | `""` | Absolute runtime path to password file, e.g. `/run/secrets/voip/<client>` (required when enabled; only the path enters the store) |
| `clients.<name>.did` | str or null | null | Public number / DID, E.164 without `+` (eventphone: Guru3 extension; required when enabled; `client_uri` + inbound routing) |
| `clients.<name>.contactUser` | str or null | null | Head number for `contact_user`/AOR contact (falls back to `did`) |
| `clients.<name>.inboundExtension` | str or null | null | Local target for inbound calls (required when enabled) |
| `clients.<name>.faxDids` | list of str | `[]` | Inbound numbers routed to fax receive (`[fax-in]`, needs `asteriskLocal.fax`) instead of `inboundExtension` |
| `clients.<name>.displayName` | str | `""` | Caller-ID display name (needs CLIP No Screening + From Display in my.easybell) |
| `clients.<name>.codecs` | list of str | `[alaw ulaw g722]` | Allowed codecs in Easybell order |
| `clients.<name>.localPatterns` | list of str | `[]` | Dial patterns in `[from-internal]` routed out via this trunk (e.g. EPVPN `["_0X." "_[2-7]XXX"]` + `"110" "112"`; keep local numbers outside these ranges) |
| `clients.<name>.enable` | bool | true | Dormant when false |
| `localTest.enable` | bool | false | Provider-free test extension (needs `asteriskLocal.enable`; dial 999 → playback) |
| `localTest.extension` | str | `"999"` | Test extension number |
| `localTest.callerId` | str | `"VoIP Test"` | Label (docs only) |

When enabled: asserts (known provider, username + absolute `passwordFile`, non-null registrar, unique + non-null DIDs, `inboundExtension` set, `asteriskLocal.enable` for live trunks; warns on `/nix/store` password paths and transport mismatches), writes non-secret descriptors to `/etc/voip/clients/<name>.conf`, sets `dnsmgr.conf` (`enable=yes`, refresh 90s), appends the test extension via `asteriskLocal.extraExtensions`, runs oneshot `voip-check.service` (credential files exist) and `voip-render-trunks.service` (injects runtime passwords into `/run/asterisk/voip-{trunks,extensions}.conf` before `asterisk.service`; Asterisk pulls them via `#include`, placeholders pre-created by tmpfiles). Password rotation: update secret, then `systemctl restart voip-render-trunks && asterisk -rx 'core reload'` (config changes re-render automatically via unit change; secret bytes can't be a Nix trigger).

**Network (documented, not implemented):** Easybell needs SIP 5060/5064 UDP+TCP (TLS 5061) + RTP 20000–50000. `asteriskLocal.openFirewall` currently opens RTP 10000–20000 only — align before go-live. Transport `local_net`/`external_*_address` (NAT) and `[global] endpoint_identifier_order` are open follow-ups.

---

### `uptime-kuma-sync.nix`

Declarative Uptime Kuma monitors (GitOps API sync, host-side on `mireo`). Options namespace: `services.uptime-kuma-sync.*`. The nixpkgs module only covers server knobs — this reconciles the monitor set via `python3Packages.uptime-kuma-api`: Nix is authoritative (missing created, drifted updated, extras **deleted**).

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable sync service + daily timer |
| `apiUrl` | str | `"http://10.8.0.9:3001"` | Base URL (direct VM, no Caddy dependency) |
| `username` | str | `"lucy"` | Admin user for API login |
| `passwordFile` | str | `""` | Absolute runtime path, e.g. `/run/secrets/uptime-kuma/admin-password` (required) |
| `monitors.<name>.type` | enum | required | `http` / `ping` / `port` / `dns` |
| `monitors.<name>.target` | str | required | URL (http) or hostname/IP (ping/port/dns) |
| `monitors.<name>.port` | port or null | null | Required for `port` |
| `monitors.<name>.interval` | positive int | 60 | Seconds between checks |
| `monitors.<name>.maxRetries` | unsigned int | 1 | Retries before DOWN |
| `monitors.<name>.dnsServer` | str | `"10.8.0.1"` | Resolver for `dns` (default tests our own dnsmasq) |
| `monitors.<name>.dnsType` | str | `"A"` | Record type for `dns` |
| `monitors.<name>.group` | str | `"Homelab"` | Status page category (site): `Homelab` / `Internet` / `Remote` (unknown names sort last) |
| `monitors.<name>.tags` | attrs | `{}` | Extra monitor tags (`{ role = "metrics"; }`); target address always tagged; additive only, UI tags survive |
| `statusPage.enable` | bool | false | Single public page (`/status/<slug>`, all Nix monitors, others deleted) |
| `statusPage.slug` / `.title` / `.description` | str | `"homelab"` / `"Homelab Status"` / … | Page identity |

Timer-driven `uptime-kuma-sync.service` (oneshot, after `microvm@uptime-kuma`, deliberately NOT in `multi-user.target` so a Kuma outage can never fail a switch/rollback) + `uptime-kuma-sync.timer` (`OnBootSec=10m` + daily, Persistent). Monitors land in site categories on the status page (`Homelab` / `Internet` / `Remote`, per-monitor `group`, default `Homelab`) with `tags` (auto `target` address + custom map, additive only). Sync after monitor changes: `systemctl start uptime-kuma-sync`. Dry-run preview without writes: `/etc/uptime-kuma-sync/preview`. Notifications are NOT managed (none exist; needs channel + secrets — follow-up). Kuma ≥2.1 needs the in-script `save_status_page` backport (upstream lib unmaintained); covered by a runtime test in `tests/default.nix`.

### `mopidy.nix`

Mopidy music server on the mireo host (replaced the kodi music-box VM, Oct 2026): local `/data/Jellyfin/Music` + Jellyfin backend + streams/radio to the USB mixer (Behringer Xenyx 302USB) via direct ALSA. Clients: MPD protocol `:6600` (M.A.L.P., mpc) + Iris web UI behind Caddy (`music.home.arpa`).

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable mopidy + ympd-less Iris stack |
| `musicDirectory` | path | `/data/Jellyfin/Music` | Local library (Jellyfin media dir) |
| `alsaDevice` | str | `"hw:CARD=CODEC,DEV=0"` | Stable ALSA name (verify with `aplay -L`) |
| `jellyfinHost` / `jellyfinUser` | str | `10.8.0.10:8096` / `mopidy` | Jellyfin backend (password via sops `mopidy/jellyfin-password`) |

Extension set: `mopidy-mpd`, `mopidy-local`, `mopidy-jellyfin`, `mopidy-somafm`, `mopidy-iris`. Spotify/SoundCloud/YouTube deliberately NOT wired (all fragile as of Oct 2026; Deezer has no viable extension).

---

### `audio-stream.nix`

Sender-side module. Creates PipeWire tunnel sink → remote PulseAudio TCP receiver.
Used on the desktop host.

Options namespace: `hq.audio.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `streamTo` | str | `""` | Hostname/IP of remote PulseAudio TCP receiver (:4713) |

When `streamTo != ""`: loads `module-tunnel-sink` → connects to `${streamTo}:4713`.
Sink appears as `Remote Audio (<host>)` on sender.

---

### `fonts.nix`

Installs font packages declared via `lucy.fonts.*` module flags (e.g. `lucy.fonts.inter = true`).

`profiles/desktop.nix` installs **Iosevka** and selects it for serif, sans-serif
and monospace defaults. Nerd Font symbols and Noto Color Emoji remain fallback
fonts. The Inter flag only installs that optional font; it no longer overrides
desktop defaults. Stylix and the explicit app configs use Iosevka for GTK/GNOME,
terminals/editors, launchers, notifications, lockscreens, media text and bars
(including dwlb). Existing document or website fonts are not forcibly replaced.

---

### `gnome.nix` / `gnome-extensions.nix`

GNOME shell configuration. `lucy.gnome.enable` flag. Extensions manager for GNOME shell extensions. Includes `gvfs` + Avahi client (`nssmdns4`) for Nautilus NFS autodiscovery via mDNS.

GNOME/GDM is enabled on p53. SwayFX is configured through upstream
`programs.sway` plus Home Manager settings, not a separate custom NixOS module.

### `ewm.nix`

`lucy.ewm.enable` adds the Emacs Wayland Manager session from the pinned `ewm`
input. Its compositor and Emacs packages use that input's own nixpkgs. The
session-scoped `ewm-idle`/`ewm-lock` services lock after five minutes, before
suspend and on `Super+L`; the locker waits for Wayland lock acknowledgement.
Enabled on p53; bring your own Emacs init. See [host notes](hosts.md#ewm-alongside-gnome-and-swayfx).

### `plasma.nix`

`lucy.plasma.enable` enables Plasma 6; `displayManager` selects `greetd`
(default) or `sddm`. Selecting SDDM disables GDM/greetd and chooses the installed
`niri` session when enabled, otherwise `plasma`. Disabled on p53.

### `sunshine.nix`

`lucy.sunshine.enable` enables the Sunshine host for Moonlight.
`openFirewall`, `capSysAdmin` (DRM/KMS capture) and `autoStart` default to true.
Settings/applications remain unmanaged so pairing and configuration stay editable
in `https://localhost:47984`. The module preserves Avahi discovery using
`services.avahi.settings.publish`. Enabled on p53.

---

### `hm-base.nix`

Home Manager base configuration imported at the NixOS level. Sets up `home-manager.useGlobalPkgs`, `useUserPackages`, and passes `frameworkLib` and other `specialArgs` into the home-manager evaluation.

---

### `serial-getty.nix`

Options namespace: `lucy.serialGetty.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `disabled` | list of str | `[]` | Serial TTYs whose systemd getty units get disabled (e.g. p53 disables ttyS0-3) |

---

### `latex.nix`

Options namespace: `lucy.latex.*` — `enable` installs TeX Live (texliveSmall), latexmk, biber, texlab, zathura.

---

### `comfyui.nix`

Options namespace: `lucy.comfyui.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable ComfyUI (Stable Diffusion web UI) service |
| `gpuSupport` | enum (none/cuda/rocm) | `"cuda"` | GPU backend |
| `port` | port | 8188 | Web UI port |
| `openFirewall` | bool | false | Open the port in the firewall |

---

### `packages.nix`

Options namespace: `lucy.*`

| Option | Type | Description |
|--------|------|-------------|
| `basePackages` | list of package | User packages from host data (installed via `users.users.lucy.packages`) |
| `hostPackages` | list of package | Extra host-level user packages |
| `<name>` | bool | One toggle per entry in `data/packages/system.nix`; enabled entries resolve via their `targets` |

---

### `nixfleet.nix` (M1 — Sep 2026, mireo runtime control plane)

Options namespace: `lucy.nixfleet.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | `false` | Enable nixfleet control plane (both API and agent services become available when their packages are set) |
| `role` | enum `api`/`agent`/`cli` | required when `enable` | Declarative role — used by `nixfleet/manifest.nix` to compute `apiHost` and `plugins`; **service creation is now package-gated, not role-gated** (M1 fix): any host with `enable` + `api.package` runs `nixfleet-api`, any with `enable` + `agent.package` runs `nixfleet-agent`, so `mireo` as `role = "api"` can also run the agent |
| `api.package` | `nullOr package` | `null` (set via `flake.nix` `lib.mkDefault nixfleetPkgs.api`) | `nixfleet-api` binary |
| `api.port` | port | `8443` | API listen port (mireo firewall `br0` now allows `8443`) |
| `api.artifactsDir` | path or package | required | Directory with `manifest.json` + `ui.json`; mireo copies committed artifacts into a `nixfleet-artifacts` derivation so they survive source GC |
| `api.webDir` | `nullOr path` | `null` | Built `nixfleet-web` SPA dir served at `/` with SPA fallback to `index.html`; currently unset on mireo, frontend built separately as `nixfleet-web` |
| `api.proxy` | `attrsOf {target: str, subPath: bool}` | `{}` | Reverse-proxy routes at `/apps/<name>` |
| `agent.package` | `nullOr package` | `null` (`nixfleetPkgs.agent`) | `nixfleet-agent` binary |
| `agent.endpoint` | str | `"wss://nixfleet.lan:8443/api/v1/ws"` | API WS endpoint (future) |
| `agent.tokenFile` | `nullOr path` | `null` | Bearer token file (sops, `0600`) |
| `agent.plugins` | `listOf str` | `["systemd" "journal" "metrics"]` | Enabled agent plugins (mireo: same) |
| `agent.filesRoots` | `listOf path` | `[]` | Allowlist for files plugin |
| `agent.terminalUser` | str | `"lucy"` | User for browser terminal |
| `ui.navigation` | `listOf {label, path, page}` | `[]` | Extra nav entries merged into `ui.json` |
| `ui.dashboardWidgets` | `listOf {type, host, dataSource, refreshMs, config}` | `[]` | Extra dashboard widgets |
| `ui.pages` | `attrsOf {enabled: bool}` | `{}` | Per-page feature toggles |
| `rbac` | `listOf {role, action, resource}` | `[]` (defaults to `admin * *`) | Permission policy |

When `enable`:
- `systemd.services.nixfleet-api` (if `api.package` set): `ExecStart = ${api.package}/bin/nixfleet-api --manifest ${artifactsDir}/manifest.json --ui ${artifactsDir}/ui.json [--web ${webDir}]`, `DynamicUser`, `StateDirectory=nixfleet`, `wantedBy multi-user, after network.target`
- `systemd.services.nixfleet-agent` (if `agent.package` set): `ExecStart = ${agent.package}/bin/nixfleet-agent`, `DynamicUser`, `after network-online.target`, stays alive with 30s heartbeat (`runtime.CollectSystem`)

Enabled on `mireo` via `data/hosts/mireo/settings.nix` (`enable = true; role = "api"; api.port = 8443;` store-backed `artifactsDir`) + `flake.nix` `nixfleetPkgs.*` defaults. `p53` not enabled.

**M1 API (DONE, 7a05039, Sep 2026)**: `GET /api/v1/hosts`, `/:host/health` (`healthy|degraded|critical|unknown`, `failedUnits`), `/:host/resources` (`/proc` → cpu/ram/swap/load/disk/procs), `/:host/network` (`ip -j addr/link` → interfaces/addrs/state), `/:host/vms` (merged `configured` from manifest + `runtime` via `systemctl is-active microvm@<name>` validated → state/mem/vcpu/ip/ports), `/:host/systemd/failed` (`systemctl --failed` → unit list). Typed Go structs (`nixfleet/api/manifest`, `nixfleet/api/runtime`), `404` for unknown host/vm, `503` when agent not local (mireo observability only — no WS yet).

**Frontend (M1)**: `HostOverview` (health + failed units), `VMTable` (VMs from the committed manifest, columns: Name|IP|State|vCPU|RAM|Health|Ports), `SystemdFailed` table on dashboard. Pages: `/vms` (list + state), `/network` (interfaces table). Dark dense monospace styling. Regenerate artifacts after VM changes; mireo currently configures 18 VMs. See `nixfleet/api/runtime` and `nixfleet/docs/architecture.md`.

### `topology.nix`

Reads `lucy.topology.*` (set in host data) and forwards it to nix-topology's `topology.self` for diagram rendering.

---

### `deskflow.nix`

Options namespace: `hq.deskflow.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable deskflow keyboard/mouse sharing |
| `role` | enum (server/client) | `"client"` | server shares KBM; client is remote-controlled |
| `serverAddress` | str | `"p53"` | Server host for client mode |
| `screenLayout` | attrs of submodules | `{}` | Server screen links (left/right/up/down) |

Generates `settings.ini` + (server) `server.conf`, runs `deskflow-core` as a systemd service under user `lucy`.

---

### `waydroid.nix`

Options namespace: `lucy.waydroid.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | false | Enable Waydroid Android container |
| `gapps` | bool | true | Initialize with Google Apps (GAPPS) image |

When enabled: enables `virtualisation.waydroid` with `pkgs.waydroid-nftables`,
avoiding a dependency on legacy `ip_tables` kernel modules. A oneshot service
(`waydroid-gapps-init`) runs the selected package's `waydroid init -s GAPPS`
on first boot if `system.img` is absent.

---

### `waybar.nix`

Options namespace: `lucy.waybar.*`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `installFonts` | bool | false | Install Waybar fonts system-wide |
| `nerdFonts` | list of package | `[nerd-fonts.hack nerd-fonts.symbols-only]` | Nerd Font families for bar glyphs |

---

## Home Manager Modules (`modules/home/`)

Auto-imported via `modules/home/default.nix` which pulls in: `niri.nix`, `opencode.nix`, `ssh.nix`, `stylix.nix`, `waybar.nix`.

Niri and Waybar remain available but are disabled in the current desktop bundle,
as are Eww, Dunst and Rofi. p53 enables Home Manager's SwayFX/Fuzzel/Mako
configuration separately for its Sway session. GNOME uses its own shell and
notifications; dwl-scroll uses its session-scoped bar/launcher helpers.

---

### `home/niri.nix`

Activated by `programs.niri.enable = true`.

Generates a full `~/.config/niri/config.kdl` using frameworkLib KDL renderers and the active Stylix palette. Config includes:

- **Input:** keyboard (numlock on), touchpad (tap + natural scroll)
- **Layout:** 22px gaps, center-on-overflow, 3px border (base0E active, base03 inactive), drop shadow
- **Startup:** polkit agent, xwayland-satellite, swaybg wallpaper (if `WALLPAPER` set), waybar or eww
- **Window rules:** Firefox PiP → floating; all windows → 16px corner radius
- **Lock screen:** swaylock-effects with Stylix colors, blur, clock
- **wlogout:** lock, logout, sleep, reboot, shutdown
- **Keybindings:**
  - `Alt+Enter` → st (native Wayland)
  - `Alt+D` → fuzzel
  - `Alt+Ctrl+Escape` → lock
  - `Alt+O` → toggle overview
  - `Alt+W` → close window
  - `Alt+F` / `Alt+Shift+F` → maximize / fullscreen
  - `Alt+V` → toggle floating
  - `Alt+[1-9]` / `Alt+Ctrl+[1-9]` / `Alt+Shift+[1-9]` → workspace focus/move-column/move-window
  - Arrow keys + HJKL for navigation/movement
  - Media keys (volume, brightness, playback) work when locked

Packages installed: blueman, brightnessctl, grim, networkmanagerapplet, playerctl, slurp, swaylock-effects, wl-clipboard, wlogout.

---

### `home/waybar.nix`

Activated by `programs.waybar.enable = true`.

Top bar, 42px height, 14px top margin, 18px left/right margin. Styled with Stylix palette (gradient bar, card-style modules, rounded corners).

Modules:
| Position | Modules |
|----------|---------|
| Left | niri/workspaces, niri/window |
| Center | mpris |
| Right | custom/notifications, idle_inhibitor, clock, network, pulseaudio, battery, cpu, memory, tray, custom/power |

Notable behaviors:
- mpris: click → play/pause, middle-click → notify-send with album art, right-click → fuzzel player picker, scroll → prev/next
- custom/notifications: polls makoctl every 3s, click → dismiss all, right-click → toggle mako mode
- custom/power: click → wlogout
- cpu/memory: click → the default terminal (st) + btop

---

### `home/stylix.nix`

When `stylix.enable` is true: sets polarity dark, enables most stylix targets (waybar, GTK, bat, btop, fzf, firefox), disables alacritty/mako/rofi/zathura targets (those have custom configs). Removes legacy Kvantum symlink on activation.

Serif, sans-serif and monospace families all use Iosevka; this also supplies the
font to targets that do not have a per-app override.

---

### `home/ssh.nix`

SSH client config. Known hosts and connection options.

---

### `home/opencode.nix`

opencode AI coding tool configuration.

---

### `home/dunst.nix`

Dunst notification daemon configuration. Auto-disabled while `programs.niri.enable` is true (niri setups use mako).
