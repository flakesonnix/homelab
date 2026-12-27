# OpenClaw agent gateway (microVM on br0) with the host-local Ollama
# model on mireo's GTX 1070 (see gpu.nix): the guest talks to the daemon
# at 10.8.0.1:11434 over br0 (the host firewall already allows 11434
# there). No messaging channels are configured — Control UI/TUI only;
# channels are added later via the writable config in the data volume.
# Dashboard: https://openclaw.home.arpa via host Caddy (ldap-guard +
# token auth; DNS terminates on mireo .1), direct :18789 on the guest
# also works with the token.
#
# Known issues (verified live 2026-12-14, still open 2026-12-27):
# - Control UI returns 503 "assets could not be prepared": the nixpkgs
#   openclaw build stamps its bundled UI assets with a build timestamp
#   that mismatches the expected one ("Stale Control UI assets ...
#   Reinstall OpenClaw"). Pinned and upstream-master nixpkgs ship the
#   identical 2026.10.5 package, so a flake update alone will not fix
#   it. TUI/CLI (`openclaw agent`, infer) work over SSH; the dashboard
#   needs a nixpkgs override (build UI before the stamp) or a custom
#   controlUi.root pointing at a consistently-stamped prebuilt UI.
# - The previous 7B coder model sometimes emitted raw tool-call JSON
#   as its reply in agent turns (weak tool model); plain inference
#   (`openclaw infer model run`) was clean. Default model is now
#   qwen3:8b — retest an agent (tool) turn after the next deploy.
# - Template-vs-volume trap: openclaw-setup copies the template to the
#   data volume only if missing, and the gateway rewrites its config
#   there. Template changes (model, bind, channels) reach a running
#   guest only after deleting
#   /var/lib/openclaw/.openclaw/openclaw.json on the volume (the token
#   file survives) or merging via `openclaw config set` in-guest.
{
  pkgs,
  lib,
  ...
}:
let
  vmIp = (import ./vm-ips.nix).openclaw;
  # Host Ollama models (2026-12-27): qwen3:8b (pulled 2026-12-15) and
  # qwen2.5-coder:7b-instruct-q4_K_M. Default is qwen3:8b (stronger
  # tool caller; the coder model emitted raw tool-call JSON, see
  # header). Context is capped at 16k: the host serves it at 4k by
  # default, and 16k of KV cache still fits the 8 GiB GTX 1070 easily.
  ollamaModel = "qwen3:8b";
  # Control UI 503 fix attempt: nixpkgs runs `pnpm build` before
  # `pnpm ui:build`, so the gateway embeds a build stamp that predates
  # the UI assets and rejects them as stale. Build the UI first so
  # both stamps agree. The assert fails eval (not silently) if the
  # nixpkgs buildPhase shape changes — then update the pattern or
  # drop the override once upstream fixes the order.
  openclaw = pkgs.openclaw.overrideAttrs (old: {
    buildPhase =
      let
        # Indented-string stripping removes the source indentation, so
        # the phase lines have no leading whitespace in the value.
        swapped =
          lib.replaceStrings
            [
              "pnpm build\npnpm ui:build"
            ]
            [
              "pnpm ui:build\npnpm build"
            ]
            old.buildPhase;
      in
      if swapped == old.buildPhase then
        throw "openclaw-ui-fix: nixpkgs buildPhase pattern changed — update the swap override in openclaw-microvm.nix"
      else
        swapped;
  });
  # Deployed to the data volume on first boot (openclaw-setup) because
  # the gateway rewrites its config (meta stamp, last-good copy) and
  # requires a writable regular file. The gateway token is injected via
  # env substitution (${OPENCLAW_GATEWAY_TOKEN} from token.env) so the
  # template in the store stays secret-free.
  openclawConfig = {
    gateway = {
      mode = "local";
      bind = "lan";
      port = 18789;
      auth = {
        mode = "token";
        token = "\${OPENCLAW_GATEWAY_TOKEN}";
      };
      # bind=lan only seeds localhost origins by default (gateway log
      # 2026-12-14); the dashboard is opened from LAN browsers, so allow
      # the VM's own names explicitly. The https origin is the host
      # Caddy reverse proxy (settings.nix, ldap-guard in front).
      controlUi.allowedOrigins = [
        "https://openclaw.home.arpa"
        "http://openclaw.home.arpa:18789"
        "http://${vmIp}:18789"
      ];
      # Caddy on mireo (.1) is the only proxy in front of the gateway.
      trustedProxies = [ "10.8.0.1" ];
    };
    models.providers.ollama = {
      # Native Ollama API (no /v1 — that breaks tool calling, see
      # https://docs.openclaw.ai/providers/ollama).
      baseUrl = "http://10.8.0.1:11434";
      apiKey = "ollama-local";
      api = "ollama";
      timeoutSeconds = 300;
      models = [
        {
          id = ollamaModel;
          name = ollamaModel;
          reasoning = false;
          input = [ "text" ];
          contextTokens = 16384;
          params = {
            num_ctx = 16384;
            keep_alive = "15m";
          };
        }
      ];
    };
    agents.defaults = {
      model.primary = "ollama/${ollamaModel}";
      workspace = "/var/lib/openclaw/workspace";
    };
  };
in
{
  # nixpkgs flags openclaw insecure (it lets an LLM parse untrusted
  # content); the allowance lives with the jitsi-meet one in
  # data/hosts/mireo/services.nix (guest pkgs come from the host
  # instance). tests/openclaw.nix asserts the pin matches nixpkgs.
  imports = [
    (import ./mk-microvm.nix {
      name = "openclaw";
      ip = vmIp;
      # Autostart enabled 2026-12-27 (was sleep mode since the
      # 2026-12-16 RAM audit): the gateway is wanted usable by
      # default. Cost is the measured ~1.6 GiB idle guest RSS.
      autostart = true;
      # Measured need: the nixpkgs gateway process sits at 1.3 GiB RSS
      # idle and 1.8 GiB after a couple of chats (tested 2026-12-14 on
      # p53 against mireo Ollama; --max-old-space-size=1024 did not
      # bound it). 1024 MiB OOMs, and exactly 2048 hangs QEMU in early
      # kernel KASLR (microvm.nix#171 — same note as documents;
      # verified live: guest spun at 99% CPU printing nothing past
      # "Poking KASLR"). 2304 leaves guest-OS headroom on top of the
      # observed 1.8 GiB. QEMU mem is a guest cap — host RAM is only
      # paged in as the guest actually touches it.
      mem = 2304;
      vcpu = 2;
      tcpPorts = [
        22
        18789
      ];
      volumes = [
        {
          image = "openclaw-data.img";
          mountPoint = "/var/lib/openclaw";
          size = 4096;
          user = "openclaw";
          group = "openclaw";
        }
      ];
      config = {
        users.users.openclaw = {
          isSystemUser = true;
          group = "openclaw";
          home = "/var/lib/openclaw";
        };
        users.groups.openclaw = { };

        # Full agent environment: the gateway's exec/shell tools run
        # in this guest, so give them the standard toolset on PATH
        # (git, HTTP, JSON, search, scripting) instead of a bare OS.
        environment.systemPackages = with pkgs; [
          openclaw
          git
          curl
          jq
          ripgrep
          fd
          less
          procps
          file
          tree
          nodejs_22
          python3
        ];
        environment.etc."openclaw/openclaw.json".text = lib.generators.toJSON { } openclawConfig;

        # First-boot provisioning (fxsync pattern): generate the gateway
        # token once into the data volume and copy the config template
        # there. Idempotent — later boots keep the existing files.
        systemd.services.openclaw-setup = {
          description = "Generate OpenClaw gateway token and config on first boot";
          before = [ "openclaw-gateway.service" ];
          requiredBy = [ "openclaw-gateway.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            dir=/var/lib/openclaw/.openclaw
            install -d -m 0700 "$dir"
            mkdir -p /var/lib/openclaw/workspace
            if [ ! -f "$dir/token.env" ]; then
              umask 077
              token=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
              printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "$token" > "$dir/token.env"
            fi
            if [ ! -f "$dir/openclaw.json" ]; then
              cp /etc/openclaw/openclaw.json "$dir/openclaw.json"
            fi
            chown -R openclaw:openclaw /var/lib/openclaw
            chmod 0600 "$dir/token.env" "$dir/openclaw.json"
          '';
        };

        systemd.services.openclaw-gateway = {
          description = "OpenClaw gateway (local Ollama model on mireo host)";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "openclaw-setup.service"
          ];
          serviceConfig = {
            User = "openclaw";
            Group = "openclaw";
            EnvironmentFile = "/var/lib/openclaw/.openclaw/token.env";
            Environment = [
              "HOME=/var/lib/openclaw"
              "OPENCLAW_CONFIG_PATH=/var/lib/openclaw/.openclaw/openclaw.json"
            ];
            WorkingDirectory = "/var/lib/openclaw";
            ExecStart = "${openclaw}/bin/openclaw gateway run";
            Restart = "on-failure";
            RestartSec = 5;
            # Agent gateway parses untrusted content with tools: keep
            # it off the guest filesystem outside its data volume.
            ProtectSystem = "strict";
            ReadWritePaths = [ "/var/lib/openclaw" ];
            PrivateTmp = true;
            NoNewPrivileges = true;
          };
        };
      };
    })
  ];

  # The shared base expects host-provisioned SSH keys. Create only this
  # guest's keys, idempotently and before virtiofsd opens its source
  # directory (same pattern as wiki).
  systemd.services.openclaw-host-keys = {
    description = "Provision stable SSH host keys for the OpenClaw guest";
    requiredBy = [ "microvm-virtiofsd@openclaw.service" ];
    before = [ "microvm-virtiofsd@openclaw.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/openclaw/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
