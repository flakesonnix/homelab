# NanoClaw agent host (microVM on br0, 10.8.0.38 — the freed gaming slot):
# the lightweight OpenClaw-inspired assistant (nanocoai/nanoclaw) with
# per-agent Docker containers, terminal-only (no chat channel, no core
# web UI). Model traffic goes to the host Ollama on mireo's GTX 1070
# (10.8.0.1:11434, Anthropic-compatible endpoint per docs/ollama.md);
# an OpenCode Go subscription key (sops nanoclaw/opencode-go-key),
# when present, is staged into the guest for the OpenCode harness.
# All non-LAN egress leaves via Mullvad WireGuard (host-provisioned
# conf shared read-only, mullvad-wg.nix pattern); LAN destinations
# (Ollama, SSH, LLDAP) bypass the tunnel via specific routes.
# Guest accounts authenticate against mireo LLDAP via SSSD
# (linux-users group), bind user = the host-rendered admin secret.
#
# NanoClaw is built and set up at first boot inside the guest (its
# upstream model: fork the tree, run setup, agents in containers).
# The pinned source is in the store; the setup service copies it to
# the data volume, pnpm-installs online, builds the agent image with
# Docker, and patches the agent group's container.json for Ollama.
#
# Access: SSH as root (stable host keys below) or as an LLDAP user;
# terminal agent via ssh + `ncl` in the guest. Start on demand:
# `systemctl start microvm@nanoclaw` on mireo (sleep mode, like the
# former gaming/openclaw guests).
{ lib, pkgs, ... }:
let
  nanoclawSrc = pkgs.fetchFromGitHub {
    owner = "nanocoai";
    repo = "nanoclaw";
    rev = "e501c28f824f071f2cf17a58c754f029fd597085";
    hash = "sha256-gWOxJ4h5I1FY45EdjIsOWTiMpI1XYEIdn5PvD9U1M2E=";
  };
  ollamaModel = "qwen2.5-coder:7b-instruct-q4_K_M";
  # SSSD config template; __LLDAP_ADMIN_PW__ is substituted by the
  # first-boot setup service from the host-rendered secret share.
  sssdConf = ''
    [sssd]
    services = pam, nss, ssh
    domains = HOME

    [domain/home]
    id_provider = ldap
    auth_provider = ldap
    access_provider = simple
    simple_allow_groups = linux-users
    ldap_uri = ldap://10.8.0.12:3890
    ldap_search_base = dc=home,dc=arpa
    ldap_default_bind_dn = uid=admin,ou=people,dc=home,dc=arpa
    ldap_default_authtok = $SSSD_LDAP_DEFAULT_AUTHTOK
    ldap_id_use_start_tls = false
    cache_credentials = true
    entry_cache_timeout = 600
  '';
in
{
  imports = [
    (import ./mk-microvm.nix {
      name = "nanoclaw";
      ip = (import ./vm-ips.nix).nanoclaw;
      mem = 4096;
      vcpu = 2;
      tcpPorts = [ 22 ];
      volumes = [
        {
          image = "nanoclaw-data.img";
          mountPoint = "/var/lib/nanoclaw";
          size = 16384;
          user = "nanoclaw";
          group = "nanoclaw";
        }
      ];
      shares = [
        {
          tag = "nanoclaw-wg";
          source = "/var/lib/microvms/nanoclaw/wg";
          mountPoint = "/run/mullvad";
          readOnly = true;
        }
        {
          tag = "nanoclaw-secrets";
          source = "/var/lib/microvms/nanoclaw/secrets";
          mountPoint = "/run/secrets/nanoclaw";
          readOnly = true;
        }
      ];
      config = {
        users.users.nanoclaw = {
          isSystemUser = true;
          group = "nanoclaw";
          home = "/var/lib/nanoclaw";
          extraGroups = [ "docker" ];
        };
        users.groups.nanoclaw = { };

        environment.systemPackages = with pkgs; [
          nodejs_22
          pnpm_10
          git
          jq
          wireguard-tools
        ];

        # Agent containers run in guest-local Docker; state on the volume.
        # Containers get IPv6 (ULA bridge + NAT66 via the guest): their
        # resolver answers AAAA first, and without v6 forwarding apt in
        # image builds stalls on every index (verified live).
        boot.kernel.sysctl."net.ipv6.conf.all.forwarding" = 1;
        virtualisation.docker = {
          enable = true;
          daemon.settings = {
            data-root = "/var/lib/nanoclaw/docker";
            # Containers resolve directly against Mullvad DNS; the
            # wg-quick postUp route below keeps 10.64.0.1 inside the
            # tunnel for forwarded container traffic (the main-table
            # default via the LAN gateway blackholes it). The embedded
            # resolver (127.0.0.11) refuses queries in this guest
            # (verified live), and LAN AdGuard (10.8.0.30) does not
            # answer DNS for this guest at all.
            dns = [ "10.64.0.1" ];
            ipv6 = true;
            fixed-cidr-v6 = "fd00:cafe:42::/64";
          };
        };

        # Mullvad full tunnel (host-provisioned wg.conf, own keypair).
        # LAN stays direct: specific routes win over the tunnel default.
        networking.wg-quick.interfaces.nanoclawwan = {
          configFile = "/run/mullvad/wg.conf";
          autostart = true;
          postUp = ''
            gw=$(ip route get 10.8.0.1 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
            ip route add 10.8.0.0/24 via 10.8.0.1 dev "$gw" || true
            ip -6 route add fd00:cafe:1::/64 dev "$gw" || true
            ip route add 10.64.0.1 dev nanoclawwan || true
            # Prefer the tunnel over the DHCP LAN default for forwarded
            # container traffic (ECMP between the two defaults made
            # container egress flaky; tunnel egress is the intent).
            ip route add default dev nanoclawwan metric 512 || true
          '';
        };
        systemd.services.docker.after = [ "wg-quick-nanoclawwan.service" ];
        systemd.services.docker.wants = [ "wg-quick-nanoclawwan.service" ];
        # Mullvad DNS inside the tunnel, exclusively: DHCP-learned
        # LAN DNS (10.8.0.30, unreachable for this guest's containers)
        # must not leak into resolv.conf/docker upstreams.
        networking.nameservers = [ "10.64.0.1" ];
        systemd.network.networks."20-lan".dhcpV4Config.UseDNS = false;
        services.resolved.settings.Resolve = {
          DNS = "10.64.0.1";
          Domains = "~.";
          FallbackDNS = "10.64.0.1";
        };

        # LDAP guest logins (LLDAP on mireo, linux-users group). Bind
        # password via env substitution: nanoclaw-setup renders
        # /run/sssd-env from the host-shared secret before sssd starts.
        services.sssd = {
          enable = true;
          environmentFile = "/run/sssd-env"; # always rendered by nanoclaw-setup before sssd
          config = sssdConf;
        };

        # First-boot provisioning: SSSD conf from the bind secret, then
        # NanoClaw source copy + online pnpm install/build + setup:auto
        # (terminal agent only, Ollama-patched) + Docker agent image.
        systemd.services.nanoclaw-setup = {
          description = "NanoClaw first-boot setup (SSSD conf, source build, agent image)";
          wantedBy = [ "multi-user.target" ];
          before = [
            "nanoclaw.service"
            "sssd.service"
          ];
          path = with pkgs; [
            nodejs_22
            pnpm_10
            git
            jq
            docker
            coreutils
            findutils
            gnugrep
            gnused
            util-linux # script(1) pty for the setup wizard prompts
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = 1800;
          };
          script = ''
            set -u
            # --- SSSD bind password env file (0600, root-only; always
            # written so sssd's EnvironmentFile exists even without pw) ---
            pw=""
            [ -s /run/secrets/nanoclaw/ldap-bind-pw ] && pw=$(cat /run/secrets/nanoclaw/ldap-bind-pw)
            printf 'SSSD_LDAP_DEFAULT_AUTHTOK=%s\n' "$pw" > /run/sssd-env
            chmod 0600 /run/sssd-env

            app=/var/lib/nanoclaw/app
            log=/var/lib/nanoclaw/setup.log
            if [ ! -f "$app/.setup-done" ]; then
              {
                echo "=== nanoclaw setup $(date -u) ==="
                rm -rf "$app"
                mkdir -p "$app"
                cp -a ${nanoclawSrc}/. "$app"/
                chmod -R u+w "$app"
                cd "$app"
                # apt in the image build: force IPv4 (AAAA-first stalls
                # in container netns; verified live).
                sed -i "/^FROM /a RUN echo 'Acquire::ForceIPv4 \"true\";' > /etc/apt/apt.conf.d/99force-ipv4" \
                  container/Dockerfile
                export HOME=/var/lib/nanoclaw
                pnpm install --frozen-lockfile
                pnpm exec tsc
                # Provider opencode: its image policy is local-required,
                # so setup builds the sandbox image here and never
                # offers the Echo portal sign-in (the claude provider
                # path blocks on it). Clack prompts are answered by
                # feeding Enter through a pty (script) every 5s — all
                # remaining confirms default to the standard/no path;
                # a plain </dev/null aborts at the first confirm and a
                # non-pty byte stream toggles instead of submitting.
                # (REEXEC_SG=1 must NOT be set: it auto-consents the
                # portal perks flow.)
                (for i in $(seq 1 120); do sleep 5; printf '\r'; done) | \
                NANOCLAW_DISPLAY_NAME=Lucy \
                NANOCLAW_AGENT_PROVIDER=opencode \
                NANOCLAW_SKIP=channel,auth,gateway,timezone,verify,first-chat,echo-reminder \
                  script -qec "./node_modules/.bin/tsx setup/auto.ts" /dev/null \
                  || echo "setup:auto exited non-zero (see log)"

                # Route the terminal agent group to host Ollama
                # (docs/ollama.md): Anthropic-compat endpoint on the
                # LAN bypasses the tunnel via the /24 exception route.
                find "$app/data" -name container.json 2>/dev/null | while read -r cj; do
                  tmp=$(mktemp)
                  jq '.env.ANTHROPIC_BASE_URL="http://10.8.0.1:11434"
                    | .env.NO_PROXY="localhost,127.0.0.1,10.8.0.1"
                    | .env.no_proxy="localhost,127.0.0.1,10.8.0.1"
                    | .blockedHosts=((.blockedHosts // []) + ["api.anthropic.com"] | unique)' \
                    "$cj" > "$tmp" && mv "$tmp" "$cj"
                done
                find "$app/data" -path '*/.claude-shared/settings.json' 2>/dev/null | while read -r sj; do
                  tmp=$(mktemp)
                  jq '.model="${ollamaModel}"' "$sj" > "$tmp" && mv "$tmp" "$sj"
                done

                # OpenCode Go subscription key, when provisioned.
                if [ -s /run/secrets/nanoclaw/opencode-go.key ]; then
                  install -m 0600 /run/secrets/nanoclaw/opencode-go.key \
                    /var/lib/nanoclaw/opencode-go.key
                fi
                echo "=== setup done $(date -u) ==="
                touch "$app/.setup-done"
              } >> "$log" 2>&1 || echo "nanoclaw setup failed (see $log)" >&2
            fi
            chown -R nanoclaw:nanoclaw /var/lib/nanoclaw/app /var/lib/nanoclaw/data 2>/dev/null || true
            touch /var/lib/nanoclaw/.setup-attempted
          '';
        };
        systemd.services.sssd.requires = [ "nanoclaw-setup.service" ];
        systemd.services.sssd.unitConfig.After = [ "nanoclaw-setup.service" ];

        systemd.services.nanoclaw = {
          description = "NanoClaw host process (terminal agent, Ollama on mireo host)";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "nanoclaw-setup.service"
            "docker.service"
            "wg-quick-nanoclawwan.service"
          ];
          unitConfig.ConditionPathExists = "/var/lib/nanoclaw/app/dist/index.js";
          serviceConfig = {
            User = "nanoclaw";
            Group = "nanoclaw";
            Environment = [
              "HOME=/var/lib/nanoclaw"
              "NODE_ENV=production"
            ];
            WorkingDirectory = "/var/lib/nanoclaw/app";
            ExecStart = "${pkgs.nodejs_22}/bin/node dist/index.js";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
      };
    })
  ];

  # Sleep mode: start on demand (`systemctl start microvm@nanoclaw`).
  microvm.vms.nanoclaw.autostart = lib.mkForce false;

  # OpenCode Go subscription key: add to hosts/mireo/secrets.yaml as
  #   nanoclaw.opencode-go-key: "<key>"
  # (sops hosts/mireo/secrets.yaml on the machine holding the age key).
  # Until the key exists, sops activation of this host secret fails
  # loudly instead of silently running without the subscription.
  sops.secrets."nanoclaw/opencode-go-key" = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  # Render the guest-visible secret share from host sops secrets
  # (OpenCode Go key + LLDAP bind password for SSSD), root-only.
  systemd.services.nanoclaw-host-secrets = {
    description = "Render nanoclaw guest secret share (OpenCode Go key, LDAP bind pw)";
    wantedBy = [ "multi-user.target" ];
    before = [ "microvm@nanoclaw.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      install -d -m 0700 /var/lib/microvms/nanoclaw/secrets /var/lib/microvms/nanoclaw/wg
      if [ -s /run/secrets/nanoclaw/opencode-go-key ]; then
        install -m 0600 /run/secrets/nanoclaw/opencode-go-key \
          /var/lib/microvms/nanoclaw/secrets/opencode-go.key
      fi
      if [ -s /run/secrets/lldap/admin-password ]; then
        install -m 0600 /run/secrets/lldap/admin-password \
          /var/lib/microvms/nanoclaw/secrets/ldap-bind-pw
      fi
    '';
  };
  systemd.services."microvm@nanoclaw" = {
    requires = [
      "nanoclaw-host-secrets.service"
      "mullvad-nanoclaw-conf.service"
    ];
    after = [
      "nanoclaw-host-secrets.service"
      "mullvad-nanoclaw-conf.service"
    ];
  };

  # Stable SSH host keys, provisioned on the host like the other guests.
  systemd.services.nanoclaw-host-keys = {
    description = "Provision stable SSH host keys for nanoclaw";
    requiredBy = [ "microvm-virtiofsd@nanoclaw.service" ];
    before = [ "microvm-virtiofsd@nanoclaw.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/nanoclaw/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
