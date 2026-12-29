# Thin wrapper around the upstream mautrix-whatsapp / mautrix-discord
# NixOS modules for a Synapse running in the same guest (loopback only).
# The upstream modules own their appservice registrations
# (registerToSynapse, dataDir on a persistent volume); bridge secrets
# reach the units as systemd credentials rendered from SOPS, never via
# the world-readable Nix store.
{
  lib,
  config,
  ...
}:
let
  cfg = config.lucy.services.matrixBridges;
  serverName = config.lucy.services.matrix.serverName;
  permissions = {
    "${serverName}" = "user";
    "${cfg.adminMxid}" = "admin";
  };
  verificationLevels = {
    receive = "unverified";
    send = "unverified";
    share = "cross-signed-tofu";
  };
in
{
  options.lucy.services.matrixBridges = lib.mkOption {
    type = lib.types.submodule (
      { config, ... }: {
        options = {
          # MXID with bridge admin rights (!wa / !discord login commands).
          adminMxid = lib.mkOption {
            type = lib.types.nonEmptyStr;
            default = "@lucy:nix2twink.gay";
          };
          whatsapp = lib.mkOption {
            type = lib.types.submodule (_: {
              options = {
                enable = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
                # SOPS-rendered env file in the guest (loaded as a
                # systemd credential, never via the Nix store).
                secretFile = lib.mkOption {
                  type = lib.types.path;
                  default = "/run/secrets/communication/whatsapp-env";
                };
              };
            });
          };
          discord = lib.mkOption {
            type = lib.types.submodule (_: {
              options = {
                enable = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
                secretFile = lib.mkOption {
                  type = lib.types.path;
                  default = "/run/secrets/communication/discord-env";
                };
              };
            });
          };
        };
      }
    );
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.whatsapp.enable {
      services.mautrix-whatsapp = {
        enable = true;
        # Credential populated from cfg.whatsapp.secretFile below. The
        # module envsubst's $VARS from this file in preStart and injects
        # MAUTRIX_WHATSAPP_BRIDGE_LOGIN_SHARED_SECRET (double-puppeting)
        # into double_puppet.secrets without touching the store.
        environmentFile = "/run/credentials/mautrix-whatsapp.service/whatsapp-env";
        settings = {
          # Upstream default is http://localhost:8448 (Dendrite); our
          # Synapse listens on 8008 in this same guest.
          homeserver = {
            address = "http://localhost:8008";
            domain = serverName;
          };
          appservice = {
            hostname = "127.0.0.1";
            address = "http://127.0.0.1:29318";
          };
          network.history_sync.request_full_sync = false;
          bridge = {
            backfill = {
              enabled = true;
              max_initial_messages = 50;
            };
            # No dedicated relay login exists on this closed homeserver.
            relay.enabled = false;
            inherit permissions;
          };
          encryption = {
            allow = true;
            default = true;
            require = false;
            pickle_key = "$ENCRYPTION_PICKLE_KEY";
            self_sign = true;
            verification_levels = verificationLevels;
          };
          provisioning.shared_secret = "disable";
        };
      };
      systemd.services.mautrix-whatsapp.serviceConfig.LoadCredential = [
        "whatsapp-env:${cfg.whatsapp.secretFile}"
      ];
    })
    (lib.mkIf cfg.discord.enable {
      services.mautrix-discord = {
        enable = true;
        settings = {
          homeserver = {
            address = "http://localhost:8008";
            domain = serverName;
          };
          appservice = {
            hostname = "127.0.0.1";
            address = "http://127.0.0.1:29334";
          };
          bridge = {
            inherit permissions;
            avatar_proxy_key = "$AVATAR_PROXY_KEY";
            encryption = {
              allow = true;
              default = true;
              require = false;
              verification_levels = verificationLevels;
            };
          };
          provisioning.shared_secret = "disable";
        };
      };
      # The upstream module envsubst's config.yaml in the registration
      # oneshot, whose EnvironmentFile must point at that unit's own
      # credential directory (the single environmentFile option cannot
      # serve both units), so override per unit.
      systemd.services.mautrix-discord-registration.serviceConfig = {
        EnvironmentFile = lib.mkForce "/run/credentials/mautrix-discord-registration.service/discord-env";
        LoadCredential = [ "discord-env:${cfg.discord.secretFile}" ];
      };
      systemd.services.mautrix-discord.serviceConfig = {
        EnvironmentFile = lib.mkForce "/run/credentials/mautrix-discord.service/discord-env";
        LoadCredential = [ "discord-env:${cfg.discord.secretFile}" ];
      };
    })
    # Both bridges link libolm, which nixpkgs marks insecure. The pin
    # cannot live here: microvm guests get an externally created pkgs
    # instance (setting nixpkgs.config in the guest is an assertion
    # error), so it sits in the host config next to the jitsi/openclaw
    # pins (data/hosts/mireo/services.nix). Re-check on flake updates.
  ];
}
