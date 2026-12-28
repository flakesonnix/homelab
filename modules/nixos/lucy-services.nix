{
  lib,
  pkgs,
  ...
}:
{
  options.lucy.services = {
    # ── Platform services ────────────────────────────────
    postgres = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            port = lib.mkOption {
              type = lib.types.port;
              default = 5432;
            };
            databases = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule (
                  { options, ... }: {
                    options = {
                      name = lib.mkOption { type = lib.types.nonEmptyStr; };
                      owner = lib.mkOption { type = lib.types.nonEmptyStr; };
                      passwordSecret = lib.mkOption { type = lib.types.nonEmptyStr; };
                    };
                  }
                )
              );
              default = [ ];
            };
          };
        }
      );
    };

    dns = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            domain = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "home.arpa";
            };
            upstream = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ "9.9.9.9" ];
            };
            blocklists = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            forwardDomains = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
          };
        }
      );
    };

    aptCache = lib.mkOption {
      type = lib.types.submodule (_: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          # Bound to the LAN address: br0 is trusted, the WAN is not.
          listen = lib.mkOption {
            type = lib.types.str;
            default = "127.0.0.1 10.8.0.1";
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 3142;
          };
          dataDir = lib.mkOption {
            type = lib.types.path;
            default = "/var/cache/apt-cacher-ng";
          };
        };
      });
    };

    iventoy = lib.mkOption {
      type = lib.types.submodule (_: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.callPackage ../../pkgs/iventoy { };
          };
          # Runtime tree (wrapper copy, lib symlink, data/, iso/, log/).
          # iso/ holds the boot ISOs; replace it with a symlink to
          # /data/iso once the mireo data disk is back (see iventoy.nix).
          dataDir = lib.mkOption {
            type = lib.types.path;
            default = "/var/lib/iventoy";
          };
          # Daily timer fetching/updating the common ISOs into
          # <dataDir>/iso (scripts/iventoy-fetch-isos.sh).
          autoFetchIsos = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
        };
      });
    };

    reverseProxy = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            domain = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "home.arpa";
            };
            publicDomains = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            internalDomains = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            tlsEmail = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
          };
        }
      );
    };

    # ── Application services ────────────────────────────
    nextcloud = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            host = lib.mkOption { type = lib.types.nonEmptyStr; };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/nextcloud";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "nextcloud";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "nextcloud";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/nextcloud";
            };
            adminPasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/nextcloud";
            };
          };
        }
      );
    };

    syncthing = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/syncthing";
            };
            ports = lib.mkOption {
              type = lib.types.listOf lib.types.port;
              default = [
                8384
                22000
              ];
            };
          };
        }
      );
    };

    immich = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/immich";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "immich";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "immich";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/immich";
            };
          };
        }
      );
    };

    paperless = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/paperless";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "paperless";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "paperless";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/paperless";
            };
          };
        }
      );
    };

    woodpecker = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/woodpecker";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "woodpecker";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "woodpecker";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/woodpecker";
            };
            secretSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "devops/woodpecker-secret";
            };
          };
        }
      );
    };

    hydra = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/hydra";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "hydra";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "hydra";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/hydra";
            };
          };
        }
      );
    };

    registry = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/registry";
            };
            port = lib.mkOption {
              type = lib.types.port;
              default = 5000;
            };
          };
        }
      );
    };

    attic = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/attic";
            };
          };
        }
      );
    };

    matrix = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            serverName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              description = "Permanent Matrix server name used in user and room IDs.";
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/matrix";
            };
            databaseName = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "matrix";
            };
            databaseUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "matrix";
            };
            databasePasswordSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "database/matrix";
            };
            registrationSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "matrix/registration_shared_secret";
            };
          };
        }
      );
    };

    matrixBridges = lib.mkOption {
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

    ntfy = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/ntfy";
            };
            adminTokenSecret = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "ntfy/admin-token";
            };
          };
        }
      );
    };

    rustdesk = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/rustdesk";
            };
          };
        }
      );
    };

    mopidy = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            musicDirectory = lib.mkOption {
              type = lib.types.path;
              default = "/data/Jellyfin/Music";
            };
            alsaDevice = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "hw:CARD=CODEC,DEV=0";
            };
            jellyfinHost = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "10.8.0.1:8096";
            };
            jellyfinUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "mopidy";
            };
          };
        }
      );
    };

    minecraft = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            user = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "lucy";
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/home/lucy/mcserver";
            };
            jar = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "server.jar";
            };
            memory = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "6G";
            };
            # Open the Java port (and Geyser's Bedrock port) on tailscale0.
            tailscale = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            # Public SSH reverse tunnel target: <user>@<host>:25565 on the
            # remote side is forwarded to the local Minecraft port. null
            # disables the tunnel.
            tailscaleForwardHost = lib.mkOption {
              type = lib.types.nullOr lib.types.nonEmptyStr;
              default = null;
            };
            tailscaleForwardUser = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "root";
            };
            # Stop the server when no players are online (frees all RAM/CPU)
            # and wake it on the next join via the idle proxy. Requires
            # RCON enabled in server.properties (rcon.enabled=true and a
            # non-empty rcon.password); without it the watcher stays inactive.
            idleStop = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            idleStopMinutes = lib.mkOption {
              type = lib.types.ints.positive;
              default = 10;
            };
            javaPackage = lib.mkOption {
              type = lib.types.package;
              # Paper 26.x needs Java 25 (class file 69.0); Temurin 21 dies
              # with UnsupportedClassVersionError (seen 2026-10-03, exit 1).
              default = pkgs.temurin-jre-bin-25;
            };
          };
        }
      );
    };

    torRelay = lib.mkOption {
      type = lib.types.submodule (_: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          # Tor nickname (1-19 alphanumeric chars; uniqueness comes from
          # the generated fingerprint, not the name).
          nickname = lib.mkOption {
            type = lib.types.nonEmptyStr;
            default = "mireo";
          };
          # Published in the relay descriptor. Keep it non-personal (it is
          # public); set a routed abuse@ mailbox once one exists.
          contactInfo = lib.mkOption {
            type = lib.types.nullOr lib.types.nonEmptyStr;
            default = null;
          };
          # Loopback ORPort on this host; the gelbetasse tunnel (below)
          # exposes the same number publicly.
          orPort = lib.mkOption {
            type = lib.types.port;
            default = 9001;
          };
          # Directory port (serves the consensus as a directory cache).
          # null disables it (and its tunnel leg).
          dirPort = lib.mkOption {
            type = lib.types.nullOr lib.types.port;
            default = 9030;
          };
          # Address advertised in the descriptor (Address in torrc):
          # must resolve to the public entry point, not to this host's
          # NAT address.
          publicAddress = lib.mkOption {
            type = lib.types.nonEmptyStr;
            default = "gelbetasse.org";
          };
          # Tor bandwidth units ("5 MB", "10 MB", ...). Caps the relay so
          # it cannot saturate the shared uplink/VPS tunnel.
          bandwidthRate = lib.mkOption {
            type = lib.types.nonEmptyStr;
            default = "5 MB";
          };
          bandwidthBurst = lib.mkOption {
            type = lib.types.nonEmptyStr;
            default = "10 MB";
          };
          # SSH reverse-tunnel target (root@<host>); null = no tunnel
          # (directly reachable host, e.g. a public-IP server).
          forwardHost = lib.mkOption {
            type = lib.types.nullOr lib.types.nonEmptyStr;
            default = "gelbetasse.org";
          };
        };
      });
    };

    osm = lib.mkOption {
      type = lib.types.submodule (
        { config, ... }: {
          options = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            dataDir = lib.mkOption {
              type = lib.types.path;
              default = "/data/osm";
            };
            region = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "germany";
            };
            postgresDatabase = lib.mkOption {
              type = lib.types.nonEmptyStr;
              default = "osm";
            };
          };
        }
      );
    };
  };
}
