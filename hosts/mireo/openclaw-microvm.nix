# OpenClaw agent gateway (microVM on br0) with the host-local Ollama
# model on mireo's GTX 1070 (see gpu.nix): the guest talks to the daemon
# at 10.8.0.1:11434 over br0 (the host firewall already allows 11434
# there). No messaging channels are configured — Control UI/TUI only;
# channels are added later via the writable config in the data volume.
# Dashboard: http://openclaw.home.arpa:18789 (token auth).
#
# Known issues (verified live 2026-12-14):
# - Control UI returns 503 "assets could not be prepared": the nixpkgs
#   openclaw build stamps its bundled UI assets with a build timestamp
#   that mismatches the expected one ("Stale Control UI assets ...
#   Reinstall OpenClaw"). TUI/CLI (`openclaw agent`, infer) work; the
#   dashboard needs a nixpkgs fix or a custom controlUi.root.
# - The 7B coder model sometimes emits raw tool-call JSON as its reply
#   in agent turns (native Ollama tool calling with a weak tool model);
#   plain inference (`openclaw infer model run`) is clean. A stronger
#   tool-trained local model would fix this — config-only change.
{
  pkgs,
  lib,
  ...
}:
let
  # The only model installed on the host Ollama (2026-12-14, pulled for
  # the GPU test). Context is capped at 16k: the host serves it at 4k by
  # default, and 16k of KV cache still fits the 8 GiB GTX 1070 easily.
  ollamaModel = "qwen2.5-coder:7b-instruct-q4_K_M";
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
      # the VM's own names explicitly.
      controlUi.allowedOrigins = [
        "http://openclaw.home.arpa:18789"
        "http://10.8.0.39:18789"
      ];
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
      ip = (import ./vm-ips.nix).openclaw;
      # Measured need: the nixpkgs gateway process sits at 1.3 GiB RSS
      # idle and 1.8 GiB after a couple of chats (tested 2026-12-14 on
      # p53 against mireo Ollama; --max-old-space-size=1024 did not
      # bound it). 1024 MiB OOMs, and exactly 2048 hangs QEMU in early
      # kernel KASLR (microvm.nix#171 — same note as jellyfin/documents;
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

        environment.systemPackages = [ pkgs.openclaw ];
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
            mkdir -p "$dir" /var/lib/openclaw/workspace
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
            ExecStart = "${pkgs.openclaw}/bin/openclaw gateway run";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
      };
    })
  ];

  # Sleep mode (RAM audit 2026-12-16): no messaging channels configured
  # and nothing connects inbound today, so the gateway need not idle
  # at ~1.6 GiB guest RSS around the clock. Start on demand with
  # `systemctl start microvm@openclaw` on mireo (gaming pattern).
  # Revisit the moment a chat channel is configured — then it must
  # autostart again to receive messages.
  microvm.vms.openclaw.autostart = lib.mkForce false;

  # The shared base expects host-provisioned SSH keys. Create only this
  # guest's keys, idempotently and before virtiofsd opens its source
  # directory (same pattern as i2p/wiki/gaming).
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
