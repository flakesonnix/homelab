# nanobot agent gateway (microVM on br0), the lightweight OpenClaw-inspired
# fork (HKUDS/nanobot, single Python gateway process, pkgs/nanobot) talking
# to host-local Ollama on mireo's GTX 1070 (gpu.nix) at 10.8.0.1:11434/v1
# (OpenAI-compatible API). Sibling of the OpenClaw guest (.38, still
# imported): the upstream gateway idled at ~1.3-1.8 GiB RSS, nanobot is a
# fraction of that.
# No messaging channels are configured — WebUI (websocket channel on
# 8765, token auth) and CLI only; channels are added later via the
# writable config in the data volume.
# WebUI: http://nanobot.home.arpa:8765 (token via /auth/token flow).
{
  pkgs,
  lib,
  ...
}:
let
  nanobot = pkgs.callPackage ../../pkgs/nanobot { };
  vmIp = (import ./vm-ips.nix).nanobot;
  # Host Ollama models (2026-12-27): qwen3:8b (pulled 2026-12-15) and
  # qwen2.5-coder:7b. The coder model emitted raw tool-call JSON in
  # agent turns (see openclaw-microvm.nix); qwen3:8b is the stronger
  # tool caller. Context capped at 16k like the OpenClaw config.
  ollamaModel = "qwen3:8b";
  # Deployed to the data volume on first boot (nanobot-setup) because the
  # gateway rewrites its config and requires a writable regular file.
  # The websocket token-issue secret is injected via env substitution
  # (${NANOBOT_WEBSOCKET_SECRET} from secret.env) so the store template
  # stays secret-free.
  nanobotConfig = {
    providers.ollama.apiBase = "http://10.8.0.1:11434/v1";
    modelPresets.primary = {
      provider = "ollama";
      model = ollamaModel;
      maxTokens = 4096;
      contextWindowTokens = 16384;
    };
    agents.defaults.modelPreset = "primary";
    channels.websocket = {
      host = vmIp;
      port = 8765;
      tokenIssueSecret = "\${NANOBOT_WEBSOCKET_SECRET}";
      websocketRequiresToken = true;
      allowFrom = [ "*" ];
      streaming = true;
    };
    # No chat channels: WebUI/CLI only until a channel is configured
    # (then autostart must be revisited, see below).
    tools.restrictToWorkspace = true;
  };
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "nanobot";
      ip = vmIp;
      # Sleep mode: no messaging channels configured and nothing connects
      # inbound today, so the gateway need not idle around the clock.
      # Start on demand with `systemctl start microvm@nanobot` on mireo.
      # Revisit the moment a chat channel is configured — then it must
      # autostart again to receive messages.
      autostart = false;
      # nanobot is one Python gateway process (smoke-tested 2026-12-23
      # against host Ollama); 1536 MiB leaves headroom for chats without
      # approaching the upstream OpenClaw guest's 2304 MiB. QEMU mem is a
      # guest cap — host RAM is only paged in as the guest touches it.
      mem = 1536;
      vcpu = 2;
      tcpPorts = [
        22
        8765
      ];
      volumes = [
        {
          image = "nanobot-data.img";
          mountPoint = "/var/lib/nanobot";
          size = 4096;
          user = "nanobot";
          group = "nanobot";
        }
      ];
      config = {
        users.users.nanobot = {
          isSystemUser = true;
          group = "nanobot";
          home = "/var/lib/nanobot";
        };
        users.groups.nanobot = { };

        environment.systemPackages = [ nanobot ];
        environment.etc."nanobot/config.json".text = lib.generators.toJSON { } nanobotConfig;

        # First-boot provisioning (openclaw pattern): generate the
        # websocket secret once into the data volume and copy the config
        # template there. Idempotent — later boots keep existing files.
        systemd.services.nanobot-setup = {
          description = "Generate nanobot websocket secret and config on first boot";
          before = [ "nanobot-gateway.service" ];
          requiredBy = [ "nanobot-gateway.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            set -eu
            dir=/var/lib/nanobot/.nanobot
            install -d -m 0700 "$dir"
            mkdir -p "$dir/workspace"
            if [ ! -f "$dir/secret.env" ]; then
              umask 077
              secret=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
              printf 'NANOBOT_WEBSOCKET_SECRET=%s\n' "$secret" > "$dir/secret.env"
            fi
            if [ ! -f "$dir/config.json" ]; then
              cp /etc/nanobot/config.json "$dir/config.json"
            fi
            chown -R nanobot:nanobot /var/lib/nanobot
            chmod 0600 "$dir/secret.env" "$dir/config.json"
          '';
        };

        systemd.services.nanobot-gateway = {
          description = "nanobot gateway (local Ollama model on mireo host)";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "nanobot-setup.service"
          ];
          serviceConfig = {
            User = "nanobot";
            Group = "nanobot";
            EnvironmentFile = "/var/lib/nanobot/.nanobot/secret.env";
            Environment = [ "HOME=/var/lib/nanobot" ];
            WorkingDirectory = "/var/lib/nanobot";
            ExecStart = "${nanobot}/bin/nanobot gateway";
            Restart = "on-failure";
            RestartSec = 5;
            # Agent gateway parses untrusted content: keep it off the
            # guest filesystem outside its data volume.
            ProtectSystem = "strict";
            ReadWritePaths = [ "/var/lib/nanobot" ];
            PrivateTmp = true;
            NoNewPrivileges = true;
          };
        };
      };
    })
  ];

  # The shared base expects host-provisioned SSH keys. Create only this
  # guest's keys, idempotently and before virtiofsd opens its source
  # directory (same pattern as the openclaw guest).
  systemd.services.nanobot-host-keys = {
    description = "Provision stable SSH host keys for the nanobot guest";
    requiredBy = [ "microvm-virtiofsd@nanobot.service" ];
    before = [ "microvm-virtiofsd@nanobot.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/nanobot/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
