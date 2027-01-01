{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  vm = name: host.microvm.vms.${name}.config.config;
  dns = (vm "dns").services.adguardhome.settings;
  dnsHosts = (vm "dns").networking.hosts;
  dashboard = (vm "dash").services.homepage-dashboard;
  dashboardGroups = lib.foldl' (groups: group: groups // group) { } dashboard.services;
  dashboardTiles = lib.foldl' (tiles: tile: tiles // tile) { } (
    lib.concatLists (lib.attrValues dashboardGroups)
  );
  dashboardLinks = lib.filter (tile: tile ? href) (lib.attrValues dashboardTiles);
  communicationLinks =
    lib.optionalAttrs (vm "communication").services.matrix-synapse.enable {
      Matrix = (vm "communication").services.matrix-synapse.settings.public_baseurl;
    }
    // lib.optionalAttrs host.services.murmur.enable {
      Mumble = "mumble://${host.networking.hostName}.home.arpa:${toString host.services.murmur.port}/";
    };
  web = import ../data/network/sso-web.nix;
  serviceNames = {
    music = "10.8.0.1";
    ntfy = "10.8.0.23";
    attic = "10.8.0.1";
    vpn = "10.8.0.1";
  };
  portalPage =
    pkgs.writeText "homelab-portal.html"
      host.environment.etc."homelab-portal/index.html".text;
  portalTest = pkgs.writeText "sso-portal-test.js" ''
    const assert = require('node:assert/strict');
    const fs = require('node:fs');
    const html = fs.readFileSync(process.argv[2], 'utf8');
    assert.match(html, /SSO/);
    assert.match(html, /Pocket ID/);
    assert.doesNotMatch(html, /LLDAP|Passkey|Login-Code|Lokaler Login/);
    for (const app of ['uptime-kuma', 'sonarr', 'qbittorrent', 'grafana']) {
      assert.ok(html.includes('href="https://' + app + '.home.arpa/"'));
    }
    console.log('SSO portal verified');
  '';
  atticFixture = pkgs.writeText "attic-smoke" "Public Attic integration-test fixture\n";
  ssoBackend = pkgs.writeText "sso-backend.py" ''
    from http.server import BaseHTTPRequestHandler, HTTPServer

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            body = ("sso-fixture-backend:" + self.path).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    HTTPServer(("127.0.0.1", 8097), Handler).serve_forever()
  '';
in
# Import deduplication must not move the Minecraft grant ahead of base auth.
assert lib.hasInfix ''action.lookup("unit") == "minecraft.service"''
  host.security.polkit.extraConfig;
assert lib.hasInfix "polkit.Result.AUTH_ADMIN_KEEP" (
  builtins.head (
    lib.splitString ''action.lookup("unit") == "minecraft.service"'' host.security.polkit.extraConfig
  )
);
assert !(host.microvm.vms ? maps);
assert !(host.microvm.vms ? monerod);
assert (vm "communication").services.matrix-synapse.enable;
assert (vm "communication").services.matrix-synapse.settings.server_name == "nix2twink.gay";
assert
  (vm "communication").services.matrix-synapse.settings.public_baseurl == "https://nix2twink.gay/";
assert !(vm "communication").services.matrix-synapse.settings.enable_registration;
assert !(vm "communication").services.matrix-synapse.settings.password_config.localdb_enabled;
assert (vm "communication").services.postgresql.enable;
assert !(vm "communication").services.postgresql.enableTCPIP;
assert lib.any (volume: volume.image == "matrix-nix2twink-data.img")
  (vm "communication").microvm.volumes;
assert lib.any (volume: volume.image == "matrix-nix2twink-postgres.img")
  (vm "communication").microvm.volumes;
assert lib.all (volume: volume.image != "matrix-data.img") (vm "communication").microvm.volumes;
assert lib.any (
  share: share.source == "/run/secrets/rendered/communication" && share.readOnly
) (vm "communication").microvm.shares;
assert host.sops.templates ? "communication/lldap-bind-password";
# Rendered templates must land in the guest share source dir
# (/run/secrets/rendered/communication), not at sops-nix's
# version-dependent default path.
assert
  host.sops.templates."communication/turn.yaml".path
  == "/run/secrets/rendered/communication/turn.yaml";
assert
  host.sops.templates."communication/lldap-bind-password".path
  == "/run/secrets/rendered/communication/lldap-bind-password";
assert host.sops.templates ? "communication/matrix-oidc-secret";
assert
  host.sops.templates."communication/matrix-oidc-secret".path
  == "/run/secrets/rendered/communication/matrix-oidc-secret";
assert builtins.elem 8008 (vm "communication").networking.firewall.allowedTCPPorts;
assert !(builtins.elem 8448 (vm "communication").networking.firewall.allowedTCPPorts);
assert !(builtins.elem 8008 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts);
assert lib.hasInfix "reverse_proxy 10.8.0.23:8008"
  host.services.caddy.virtualHosts."http://nix2twink.gay".extraConfig;
# Matrix bridges (WhatsApp/Discord): same guest as Synapse, loopback
# only — their appservice ports must never open in the guest firewall.
assert (vm "communication").services.mautrix-whatsapp.enable;
assert (vm "communication").services.mautrix-discord.enable;
assert lib.elem "/var/lib/mautrix-whatsapp/whatsapp-registration.yaml"
  (vm "communication").services.matrix-synapse.settings.app_service_config_files;
assert lib.elem "/var/lib/mautrix-discord/discord-registration.yaml"
  (vm "communication").services.matrix-synapse.settings.app_service_config_files;
assert lib.elem "/run/credentials/matrix-synapse.service/whatsapp-doublepuppet-registration.yaml"
  (vm "communication").services.matrix-synapse.settings.app_service_config_files;
assert lib.elem "olm-3.2.16" host.nixpkgs.config.permittedInsecurePackages;
assert !(builtins.elem 29318 (vm "communication").networking.firewall.allowedTCPPorts);
assert !(builtins.elem 29334 (vm "communication").networking.firewall.allowedTCPPorts);
assert lib.any (volume: volume.image == "mautrix-whatsapp-data.img")
  (vm "communication").microvm.volumes;
assert lib.any (volume: volume.image == "mautrix-discord-data.img")
  (vm "communication").microvm.volumes;
assert (vm "communication").services.ntfy-sh.enable;
assert (vm "communication").services.ntfy-sh.settings.base-url == "http://ntfy.home.arpa";
# IRC bouncer via Matrix (heisenbridge) + Discord portals (mautrix-discord,
# bot+relay only). Both are loopback appservices in the guest: no new ports.
assert (vm "communication").services.heisenbridge.enable;
assert (vm "communication").services.heisenbridge.owner == "@lucy:nix2twink.gay";
assert (vm "communication").services.heisenbridge.homeserver == "http://127.0.0.1:8008";
assert (vm "communication").services.mautrix-discord.enable;
assert (vm "communication").services.mautrix-discord.registerToSynapse;
assert (vm "communication").services.mautrix-discord.settings.bridge.permissions."*" == "relay";
assert
  (vm "communication").services.mautrix-discord.settings.bridge.permissions."@lucy:nix2twink.gay"
  == "admin";
assert !(vm "communication").services.mautrix-discord.settings.bridge.federate_rooms;
assert lib.any (f: lib.hasInfix "/var/lib/heisenbridge/registration.yml" f)
  (vm "communication").services.matrix-synapse.settings.app_service_config_files;
assert lib.any (
  f: lib.hasInfix "/var/lib/mautrix-discord/discord-registration.yaml" f
) (vm "communication").services.matrix-synapse.settings.app_service_config_files;
assert lib.any (
  volume:
  volume.image == "heisenbridge-data.img" && toString volume.mountPoint == "/var/lib/heisenbridge"
) (vm "communication").microvm.volumes;
assert lib.any (
  volume:
  volume.image == "mautrix-discord-data.img"
  && toString volume.mountPoint == "/var/lib/mautrix-discord"
) (vm "communication").microvm.volumes;
assert !(builtins.elem 9898 (vm "communication").networking.firewall.allowedTCPPorts);
assert !(builtins.elem 29334 (vm "communication").networking.firewall.allowedTCPPorts);
assert
  !(builtins.elem "vm-communication" (
    builtins.attrNames (vm "communication").networking.firewall.interfaces
  ));
assert dns.querylog.interval == "24h" && !(dns.dns ? querylog);
# DNS blocklists: baseline + curated additions, all enabled with unique ids.
assert builtins.length dns.dns.filters == 5;
assert lib.all (f: f.enabled) dns.dns.filters;
assert lib.all (f: f.id != null) dns.dns.filters;
assert lib.any (f: f.name == "Hagezi Multi (ads + trackers + malware)") dns.dns.filters;
assert lib.any (f: f.url == "https://small.oisd.nl/") dns.dns.filters;
assert lib.any (
  f: f.url == "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
) dns.dns.filters;
assert !(vm "artifacts").services.dockerRegistry.enable;
assert !(builtins.elem 5000 (vm "artifacts").networking.firewall.allowedTCPPorts);
assert lib.all (volume: volume.image != "registry-data.img") (vm "artifacts").microvm.volumes;
assert (vm "artifacts").systemd.services.attic-cache-setup.serviceConfig.UMask == "0077";
assert (vm "artifacts").services.atticd.settings.api-endpoint == "https://attic.home.arpa/";
assert !(builtins.elem "postgresql.service" (vm "artifacts").systemd.services.atticd.requires);
assert (vm "remote").services.rustdesk-server.enable;
assert builtins.elem 21117 (vm "remote").networking.firewall.allowedTCPPorts;
assert builtins.elem 21116 (vm "remote").networking.firewall.allowedUDPPorts;
assert (vm "remote").services.rustdesk-server.signal.relayHosts == [ "gelbetasse.org:21117" ];
assert
  (vm "remote").services.rustdesk-server.signal.extraArgs == [
    "-k"
    "_"
  ];
assert
  (vm "remote").services.rustdesk-server.relay.extraArgs == [
    "-k"
    "_"
  ];
assert (vm "remote").systemd.services.rustdesk-signal.environment.ALWAYS_USE_RELAY == "Y";
assert host.systemd.services.rustdesk-gelbetasse-forward.serviceConfig.User == "lucy";
assert lib.all
  (
    port:
    lib.hasInfix "-R ':${toString port}:10.8.0.25:${toString port}'" host.systemd.services.rustdesk-gelbetasse-forward.serviceConfig.ExecStart
  )
  [
    21115
    21116
    21117
    21118
    21119
  ];
assert (vm "cups").hardware.printers.ensureDefaultPrinter == "Lexmark-MX410";
assert
  (builtins.head (vm "cups").hardware.printers.ensurePrinters).deviceUri
  == "ipp://lexmark.home.arpa/ipp/print";
assert lib.elem "00:21:b7:9d:18:72,10.8.0.198,lexmark" host.services.dnsmasq.settings.dhcp-host;
assert lib.elem "lexmark.intrnl.home.arpa,lexmark.home.arpa,lexmark,10.8.0.198"
  host.services.dnsmasq.settings.host-record;
assert lib.elem "lexmark.home.arpa" dnsHosts."10.8.0.198";
assert lib.elem "lexmark.intrnl.home.arpa" dnsHosts."10.8.0.198";
assert !(dnsHosts ? "fd00:cafe:1::198");
assert lib.elem "option:ntp-server,10.8.0.11" host.services.dnsmasq.settings.dhcp-option;
# Boot race guard: dnsmasq binds br0 exclusively, so it must wait for the
# device unit — otherwise "unknown interface br0" on every boot.
assert lib.elem "sys-devices-virtual-net-br0.device" host.systemd.services.dnsmasq.bindsTo;
assert lib.elem "sys-devices-virtual-net-br0.device" host.systemd.services.dnsmasq.after;
assert (vm "ntp").services.chrony.enable;
assert !host.services.mopidy.enable;
assert !(vm "musicbox").services.music-assistant.enable;
assert (vm "musicbox").microvm.mem == 1536; # raised from 512 (deno OOM, ccb6929)
assert lib.hasInfix "--audio-device=alsa/plughw:CARD=CODEC,DEV=0"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert lib.hasInfix "--af=@meter:lavfi=[equalizer=f=70:t=q:w=1.200000:g=3"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert lib.hasInfix "asplit=32[main][t0][t1]"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert lib.hasInfix
  "amerge=inputs=32,astats=metadata=1:reset=1:measure_perchannel=Peak_level+RMS_level:measure_overall=none,pan=stereo|c0=c0|c1=c1]"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert lib.hasInfix "--live-html"
  (vm "musicbox").systemd.services.musicbox-web.serviceConfig.ExecStart;
assert lib.hasInfix "musicbox-live.html"
  (vm "musicbox").systemd.services.musicbox-web.serviceConfig.ExecStart;
assert lib.hasInfix "--eq-defaults={\\\"bands\\\":[{\\\"freq\\\":70,\\\"gain\\\":3,\\\"q\\\":1.2}"
  (vm "musicbox").systemd.services.musicbox-web.serviceConfig.ExecStart;
assert builtins.elem "musicbox-player.service" (vm "musicbox").systemd.services.musicbox-web.wants;
assert builtins.elem "audio" (vm "musicbox").users.users.musicbox.extraGroups;
assert (vm "musicbox").security.polkit.enable;
assert lib.hasInfix ''action.lookup("unit") == "musicbox-player.service"''
  (vm "musicbox").security.polkit.extraConfig;
assert lib.hasInfix ''action.lookup("verb") == "restart"''
  (vm "musicbox").security.polkit.extraConfig;
assert (vm "musicbox").microvm.devices == [ ];
assert
  (vm "musicbox").microvm.qemu.extraArgs == [
    "-device"
    "qemu-xhci,id=musicbox-usb"
    "-device"
    "usb-host,bus=musicbox-usb.0,vendorid=0x08bb,productid=0x2902"
  ];
assert builtins.any (
  v: v.image == "musicbox-data.img" && v.mountPoint == "/var/lib/musicbox"
) (vm "musicbox").microvm.volumes;
assert lib.hasInfix "--state-file=/var/lib/musicbox/queue.json"
  (vm "musicbox").systemd.services.musicbox-web.serviceConfig.ExecStart;
assert (vm "musicbox").systemd.services.musicbox-web.serviceConfig.StateDirectory == "musicbox";
assert lib.all (share: !(lib.hasPrefix "/data/" share.source)) (vm "musicbox").microvm.shares;
assert !(builtins.elem 8095 (vm "musicbox").networking.firewall.allowedTCPPorts);
assert lib.hasInfix "-s 10.8.0.1 --dport 8095" (vm "musicbox").networking.firewall.extraCommands;
assert lib.hasInfix "10.8.0.35:8095"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
# musicbox: SSO gateway (oauth2-proxy-sso-1 = admins,users set on
# port 9092) — LAN guest bypass via loginBypassNetworks, off-LAN
# Pocket-ID login mandatory (/sso/oauth2/sign_in).
assert lib.hasInfix "forward_auth 127.0.0.1:9092"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
assert lib.hasInfix "remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
assert lib.hasInfix "/sso/oauth2/sign_in"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
assert lib.hasInfix "redir https://music.home.arpa{uri} 308"
  host.services.caddy.virtualHosts."http://music.home.arpa".extraConfig;
assert host.systemd.services ? ldap-guard;
# LLM-only GPU stack (gpu.nix): GTX 1070 permanently on host Ollama;
# both gaming guests (Linux .38, Windows .40) dropped 2026-12-23, and
# with them gpu-switch, VFIO passthrough, and the sunshine/steam guest.
assert !(host.microvm.vms ? gaming);
assert !(host.microvm.vms ? windows-gaming);
assert !lib.any (p: p ? name && lib.hasPrefix "gpu-switch" p.name) host.environment.systemPackages;
# smol-upload helper (smol-upload.nix): mireo -> smolkitten pool uploads
# via local-SSD staging instead of the sync-bound NFS mount.
assert lib.any (p: p ? name && p.name == "smol-upload") host.environment.systemPackages;
assert !(host.systemd.services ? pixiecore); # disabled (iVentoy): no dangling unit without ExecStart
# nanobot guest (sibling of openclaw): lightweight gateway, sleep mode.
assert !host.microvm.vms.nanobot.autostart && host.microvm.vms.openclaw.autostart;
assert (vm "nanobot").microvm.mem == 1536 && (vm "nanobot").microvm.vcpu == 2;
assert (vm "nanobot").users.users.nanobot.isSystemUser;
assert lib.any (
  v: v.image == "nanobot-data.img" && v.mountPoint == "/var/lib/nanobot" && v.size == 4096
) (vm "nanobot").microvm.volumes;
assert lib.any (p: lib.hasPrefix "nanobot-ai" (p.name or ""))
  (vm "nanobot").environment.systemPackages;
# OpenClaw guest (.38, former gaming slot): upstream gateway, autostart on.
assert host.microvm.vms.openclaw.autostart;
assert (vm "openclaw").microvm.mem == 2304 && (vm "openclaw").microvm.vcpu == 2;
assert (vm "openclaw").users.users.openclaw.isSystemUser;
assert lib.any (
  v: v.image == "openclaw-data.img" && v.mountPoint == "/var/lib/openclaw" && v.size == 4096
) (vm "openclaw").microvm.volumes;
assert host.services.ollama.enable;
assert lib.hasInfix "-DCMAKE_CUDA_ARCHITECTURES='61'" host.services.ollama.package.preBuild;
assert lib.hasInfix "-DOLLAMA_LLAMA_BACKENDS=cuda_v12" host.services.ollama.package.preBuild;
assert lib.elem 11434 host.networking.firewall.interfaces.br0.allowedTCPPorts;
assert !host.services.ollama.openFirewall;
assert !lib.elem "intel_iommu=on" host.boot.kernelParams; # no VFIO consumers left
assert lib.elem "nouveau" host.boot.blacklistedKernelModules;
assert !lib.elem "vfio_pci" host.boot.kernelModules;
assert builtins.any (p: p ? name && lib.hasInfix "nvidia" p.name) host.boot.extraModulePackages;
assert lib.elem "nvidia" host.boot.initrd.kernelModules;
# RAM audit 2026-12-14: zram swap + measured VM right-sizing.
assert host.zramSwap.enable && host.zramSwap.memoryPercent == 25;
assert
  host.boot.kernel.sysctl."vm.swappiness" == 100 && host.boot.kernel.sysctl."vm.page-cluster" == 0;
assert host.lucy.services.minecraft.memory == "4G";
assert (vm "nixarr").microvm.mem == 1792;
assert (vm "communication").microvm.mem == 1920;
# RAM audit round 2 (live guest `used`, 2026-12-14): ~3.5G less QEMU
# allocation across 13 VMs (see per-spec comments in hosts/mireo/).
assert (vm "documents").microvm.mem == 1536;
# RAM audit 3 (2026-12-16, live guest avail): small-tier right-sizing.
assert (vm "artifacts").microvm.mem == 384;
assert (vm "dash").microvm.mem == 512;
assert (vm "fxsync").microvm.mem == 512;
assert (vm "wiki").microvm.mem == 256;
assert (vm "dns").microvm.mem == 256;
# authdns guest (.41): Knot authoritative primary for the public zones
# (fallback secondary on the gelbetasse VPS, see hosts/gelbetasse/knot.conf).
assert host.microvm.vms.authdns.autostart;
assert (vm "authdns").microvm.mem == 256;
assert (vm "authdns").services.knot.enable;
assert (vm "authdns").lucy.services.authdns.enable;
assert lib.all (d: lib.any (z: z.domain == d) (vm "authdns").lucy.services.authdns.zones) [
  "bici.casa"
  "cuddles.jetzt"
  "helianthus.jetzt"
  "nix2twink.gay"
  "radmobil.casa"
  "mrtuxa.tech"
  "gelbetasse.org"
  "db210.org"
];
assert
  (lib.findFirst (z: z.domain == "gelbetasse.org") null (vm "authdns").lucy.services.authdns.zones)
  .ttl == 300;
assert
  (lib.findFirst (z: z.domain == "bici.casa") null (vm "authdns").lucy.services.authdns.zones).expire
  == 2592000;
assert (vm "cups").microvm.mem == 384;
assert (vm "remote").microvm.mem == 256;
# i2p dropped completely 2026-12-23 (VM, DNS reservation, tests, wiki).
assert !(host.microvm.vms ? "i2p");
# nixlfs dropped completely 2026-12-23 (NixLFS build VM no longer needed).
assert !(host.microvm.vms ? "nixlfs");
assert (vm "pocket-id").microvm.mem == 512;
assert (vm "radius").microvm.mem == 256;
# network-services is a retired empty stub: not imported (IP reserved).
assert !(host.microvm.vms ? "network-services");
# nanobot sleeps until manually started (no channels configured);
# openclaw autostarts since 2026-12-27.
assert !host.microvm.vms.nanobot.autostart && host.microvm.vms.openclaw.autostart;
# Guests: systemd-resolved enabled — networkd hands it the DNS servers
# and resolved owns /etc/resolv.conf; without it guests get a
# nameserver-less resolv.conf (glibc falls back to 127.0.0.1, silently
# OK only in the dns guest where AdGuard binds :53). That regression
# broke musicbox DNS 2026-12-14..16. ro-store virtiofsd caches metadata only.
assert lib.all (name: name == "dns" || (vm name).services.resolved.enable) (
  lib.attrNames host.microvm.vms
);
assert !(vm "dns").services.resolved.enable;
assert lib.any (s: s.tag == "ro-store" && s.cache == "metadata") (vm "dns").microvm.shares;
# Virtio-balloon (free-page reporting) on all guests; KSM ordered first.
assert lib.all (name: (vm name).microvm.balloon) (lib.attrNames host.microvm.vms);
assert host.systemd.services ? enable-ksm;
assert lib.all (name: lib.elem "enable-ksm.service" host.systemd.services."microvm@${name}".after) (
  lib.attrNames host.microvm.vms
);
# Autostart RAM budget (declared MiB): round-3 total after V6 reverts,
# minus jellyfin VM 2304 (host service since 2026-12-24), minus media/Immich
# (dropped 2026-12-17) and nixlfs 8G (dropped 2026-12-23),
# minus i2p dropped and nixarr 3072->1792 (both 2026-12-23 RAM trim),
# plus devops 4096 (2026-12-23, Hydra/Woodpecker), minus RAM audit
# round 4 trims (documents/communication/artifacts/wiki/dns, -896),
# plus communication 768->1920 for the Matrix bridges (heisenbridge,
# mautrix-whatsapp/-discord) (2026-12-23), plus SSO migration:
# pocket-id VM (512) added; lldap VM (384) retained for smolkitten
# POSIX/SSSD only. Plus musicbox 512->1536 (deno OOM fix), plus
# openclaw 2304 autostart again (2026-12-27), plus vaultwarden 512
# (2026-12-28), plus authdns 256 (2026-12-31, authoritative DNS),
# plus mail 1024 autostart (Stalwart cutover, 2027-01-01).
# Guards creep.
assert (
  lib.foldl' (acc: n: acc + (vm n).microvm.mem) 0 (
    lib.attrNames (lib.filterAttrs (_: v: v.autostart) host.microvm.vms)
  ) == 20480
);
assert !(host.services.uptime-kuma-sync.monitors ? network-services);
assert !lib.any (p: p ? name && lib.hasPrefix "gpu-switch" p.name) host.environment.systemPackages; # gpu-switch dropped with the gaming guests
assert dashboardTiles."LAN-VPN".href == "https://vpn.home.arpa/";
assert
  host.lucy.services.sso.protectedHosts."vpn.home.arpa".allowedGroups == [
    "admins"
    "users"
  ];
assert lib.hasInfix "unix//run/lan-vpn.sock"
  host.services.caddy.virtualHosts."https://vpn.home.arpa".extraConfig;
assert host.networking.wg-quick.interfaces.wg-lan.configFile == "/var/lib/mullvad-lan/wg.conf";
assert
  host.networking.wg-quick.interfaces.wg-lan-de-fra.configFile
  == "/var/lib/mullvad-lan-de-fra/wg.conf"
  && host.networking.wg-quick.interfaces.wg-lan-de-fra.autostart == false;
assert
  host.networking.wg-quick.interfaces.wg-lan-ch-zrh.configFile
  == "/var/lib/mullvad-lan-ch-zrh/wg.conf"
  && host.networking.wg-quick.interfaces.wg-lan-ch-zrh.autostart == false;
assert
  lib.hasInfix "startswith" host.systemd.services.mullvad-lan-conf.script
  && lib.hasInfix "nl-ams-wg-" host.systemd.services.mullvad-lan-conf.script;
assert lib.hasInfix "de-fra-wg-" host.systemd.services.mullvad-lan-de-fra-conf.script;
assert lib.hasInfix "se-sto-wg-001" host.systemd.services.mullvad-wg-conf.script;
assert lib.elem "mullvad-lan-conf.service" host.systemd.services.wg-quick-wg-lan.partOf;
assert lib.elem "multi-user.target" host.systemd.services.mullvad-lan-de-fra-conf.wantedBy;
assert host.systemd.services ? lan-vpn-dns-adguard && host.systemd.services ? lan-vpn-dns-strict;
assert
  lib.hasInfix "wg-lan-de-fra" host.systemd.services.lan-vpn.environment.LAN_VPN_EXITS
  && lib.hasInfix "wg-lan-ch-zrh" host.systemd.services.lan-vpn.environment.LAN_VPN_EXITS;
assert !host.networking.nftables.flushRuleset;
# SSO migration: authelia-ldap service is gone; Pocket ID
# (microvm.vms.pocket-id) is the OIDC issuer behind the oauth2-proxy gateway.
# LLDAP VM stays ONLY as POSIX/SSSD directory for smolkitten (no app auth).
assert host.microvm.vms ? lldap;
assert host.sops.secrets ? "lldap/admin-password";
assert !(host.systemd.services ? authelia-ldap);
assert !(builtins.hasAttr "ldap" (host.services.authelia.instances or { }));
assert host.microvm.vms ? pocket-id;
assert (vm "pocket-id").services.pocket-id.enable;
# UID-drift self-heal: DB files created as UID 998 (pocket-id then, nscd
# now) stranded SQLite CANTOPEN on 2027-01-01; setup service re-chowns.
assert (vm "pocket-id").systemd.services ? pocket-id-data-setup;
assert lib.hasInfix "chown -R pocket-id:pocket-id /var/lib/pocket-id/data"
  (vm "pocket-id").systemd.services.pocket-id-data-setup.script;
assert lib.elem "pocket-id.service" (vm "pocket-id").systemd.services.pocket-id-data-setup.before;
# SSO gateway re-enabled 2027-01-01: one oauth2-proxy instance per
# distinct allowedGroups set (admins-only iventoy + admins,users rest).
assert lib.any (name: lib.hasPrefix "oauth2-proxy-sso-" name) (lib.attrNames host.systemd.services);
assert host.sops.secrets ? "sso/oauth2-proxy-client-secret";
assert host.sops.secrets ? "pocket-id/static-api-key";
assert host.sops.secrets ? "sso/users/lucy";
assert host.sops.secrets."sso/users/lucy".key == "lldap/users/lucy";
# Pocket ID vhost proxies to the guest on :1411 (retired 410 endpoint gone).
assert lib.hasInfix "reverse_proxy 10.8.0.13:1411"
  host.services.caddy.virtualHosts."https://pocket-id.home.arpa".extraConfig;
assert
  !lib.hasInfix "410" host.services.caddy.virtualHosts."https://pocket-id.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy 10.8.0.13:1411"
  host.services.caddy.virtualHosts."http://id.helianthus.jetzt".extraConfig;
# Gateway hosts (SSO re-enabled 2027-01-01; paperless stays out for
# its API-token clients).
assert host.lucy.services.sso.protectedHosts ? "jellyfin.home.arpa";
assert !(host.lucy.services.sso.protectedHosts ? "paperless.home.arpa");
assert host.lucy.services.sso.protectedHosts ? "media.home.arpa";
assert host.lucy.services.sso.protectedHosts ? "hydra.home.arpa";
# Jellyfin: host service on mireo since 2026-12-24 (retired microVM at .10).
assert host.services.jellyfin.enable;
assert !(host.microvm.vms ? jellyfin);
assert !(import ../hosts/mireo/vm-ips.nix ? jellyfin);
assert lib.hasInfix "redir https://jellyfin.home.arpa{uri} 308"
  host.services.caddy.virtualHosts."http://jellyfin.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy http://127.0.0.1:8096"
  host.services.caddy.virtualHosts."https://jellyfin.home.arpa".extraConfig;
assert lib.hasInfix "/sso/oauth2/auth"
  host.services.caddy.virtualHosts."https://jellyfin.home.arpa".extraConfig;
assert lib.hasInfix "redir https://media.home.arpa{uri} 308"
  host.services.caddy.virtualHosts."http://media.home.arpa".extraConfig;
assert host.services.uptime-kuma-sync.monitors.jellyfin.target == "http://10.8.0.1:8096/";
assert host.systemd.services.jellyfin.unitConfig.ConditionPathIsMountPoint == "/data";
assert lib.elem "mireo-data-setup.service" host.systemd.services.jellyfin.requires;
# Tvheadend Kabel-TV: host service, loopback-only behind Caddy +
# ldap-guard (LLDAP login). Backend ACL off (--noacl) is safe only
# because the bind stays on 127.0.0.1 (module assertion).
assert host.lucy.services.tvheadend.enable;
assert lib.hasInfix "--bindaddr 127.0.0.1" host.systemd.services.tvheadend.serviceConfig.ExecStart;
assert lib.hasInfix "--noacl" host.systemd.services.tvheadend.serviceConfig.ExecStart;
assert lib.hasInfix "--http_port 9981" host.systemd.services.tvheadend.serviceConfig.ExecStart;
assert lib.hasInfix "--satip_xml http://192.168.178.1:49000/satipdesc.xml"
  host.systemd.services.tvheadend.serviceConfig.ExecStart;
assert lib.hasInfix "forward_auth 127.0.0.1:9099"
  host.services.caddy.virtualHosts."https://tv.home.arpa".extraConfig;
assert lib.hasInfix "reverse_proxy 127.0.0.1:9981"
  host.services.caddy.virtualHosts."https://tv.home.arpa".extraConfig;
assert lib.hasInfix "redir https://tv.home.arpa{uri} 308"
  host.services.caddy.virtualHosts."http://tv.home.arpa".extraConfig;
assert host.services.uptime-kuma-sync.monitors.tvheadend.target == "https://tv.home.arpa/";
assert lib.elem "tv.home.arpa" dnsHosts."10.8.0.1";
assert lib.all (
  name: name == "music.home.arpa" || (web.gateway.${name}.loginBypassNetworks or [ ]) == [ ]
) (lib.attrNames web.gateway);
assert lib.hasInfix ''ATTR{idVendor}=="08bb", ATTR{idProduct}=="2902"''
  host.services.udev.extraRules;
assert builtins.elem "musicbox-usb-permissions.service"
  host.systemd.services."microvm@musicbox".requires;
assert builtins.elem "microvm@musicbox.service"
  host.systemd.services.musicbox-usb-permissions.before;
assert lib.hasInfix "--attr-match=idVendor=08bb --attr-match=idProduct=2902 --settle"
  host.systemd.services.musicbox-usb-permissions.serviceConfig.ExecStart;
assert !(host.systemd.services.musicbox-usb-permissions.serviceConfig.RemainAfterExit or false);
assert host.services.prometheus.exporters.node.enable;
assert host.services.prometheus.exporters.node.listenAddress == "10.8.0.1";
assert lib.all (name: builtins.elem "${name}.home.arpa" dnsHosts.${serviceNames.${name}}) (
  builtins.attrNames serviceNames
);
assert builtins.elem "mireo.home.arpa" dnsHosts."10.8.0.1";
assert builtins.elem "fxsync.home.arpa" dnsHosts."10.8.0.1";
assert builtins.elem "openclaw.home.arpa" dnsHosts."10.8.0.1";
# Cockpit on smolkitten: Caddy vhost proxies to its HTTPS :9090 (.122,
# self-signed -> skip upstream verification); DNS (both resolvers) sends
# the name to mireo.
assert host.services.caddy.virtualHosts ? "http://cockpit.smolkitten.home.arpa";
assert lib.hasInfix "reverse_proxy https://10.8.0.122:9090"
  host.services.caddy.virtualHosts."http://cockpit.smolkitten.home.arpa".extraConfig;
assert lib.hasInfix "tls_insecure_skip_verify"
  host.services.caddy.virtualHosts."http://cockpit.smolkitten.home.arpa".extraConfig;
assert lib.hasInfix "header_up Host cockpit.smolkitten.home.arpa"
  host.services.caddy.virtualHosts."http://cockpit.smolkitten.home.arpa".extraConfig;
assert builtins.elem "cockpit.smolkitten.home.arpa" dnsHosts."10.8.0.1";
assert builtins.elem "cockpit.smolkitten.home.arpa" dnsHosts."fd00:cafe:1::1";
assert lib.any (lib.hasInfix "cockpit.smolkitten.home.arpa")
  host.services.dnsmasq.settings.host-record;
# dnsmasq must emit one DHCP reservation per IP (it aborts on duplicate
# dhcp-host IPs, taking LAN DNS down).
assert
  let
    reservations = host.services.dnsmasq.settings.dhcp-host;
    ips = map (r: builtins.elemAt (lib.splitString "," r) 1) reservations;
  in
  builtins.length (lib.unique ips) == builtins.length ips;
# Retired slots (.3/.14/.15/.18/.19/.21/.26/.27/.28) have no
# reservations anymore (stub guests + phantom management deleted).
assert lib.all
  (ip: !lib.any (r: lib.elem ip (lib.splitString "," r)) host.services.dnsmasq.settings.dhcp-host)
  [
    "10.8.0.3"
    "10.8.0.14"
    "10.8.0.15"
    "10.8.0.18"
    "10.8.0.19"
    "10.8.0.21"
    "10.8.0.26"
    "10.8.0.27"
    "10.8.0.28"
  ];
assert lib.all (name: host.services.caddy.virtualHosts ? "http://${name}.home.arpa") [
  "ntfy"
  "attic"
];
assert !(host.services.caddy.virtualHosts ? "http://registry.home.arpa");
assert !(host.services.uptime-kuma-sync.monitors ? registry);
assert lib.hasInfix "remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64"
  host.services.caddy.virtualHosts."https://attic.home.arpa".extraConfig;
assert builtins.elem 25565 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts;
assert builtins.elem 19132 host.networking.firewall.interfaces."tailscale0".allowedUDPPorts;
# Mumble (murmur): open to everyone on LAN/tailnet, no password or client certs.
assert host.services.murmur.enable;
assert host.services.murmur.password == "";
assert !host.services.murmur.clientCertRequired;
assert !host.services.murmur.openFirewall;
assert host.services.murmur.port == 64738;
assert builtins.elem 64738 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts;
assert builtins.elem 64738 host.networking.firewall.interfaces."tailscale0".allowedUDPPorts;
assert !(builtins.elem 64738 host.networking.firewall.allowedTCPPorts);
assert !(builtins.elem 64738 host.networking.firewall.allowedUDPPorts);
# Public endpoint without Tailscale: TCP-only SSH reverse tunnel to the VPS.
assert host.systemd.services."mumble-gelbetasse-forward".serviceConfig.User == "lucy";
assert lib.hasInfix "-R ':64738:127.0.0.1:64738' root@gelbetasse.org"
  host.systemd.services."mumble-gelbetasse-forward".serviceConfig.ExecStart;
# Jitsi Meet: public radmobil.casa (VPS TLS -> Tailscale -> mireo Caddy :80).
assert host.services.jitsi-meet.enable;
assert host.services.jitsi-meet.hostName == "radmobil.casa";
# Audio on, no prejoin mute, no P2P: media always via the JVB.
assert host.services.jitsi-meet.config.startWithAudioMuted == false;
assert host.services.jitsi-meet.config.prejoinPageEnabled == false;
assert host.services.jitsi-meet.config.p2p.enabled == false;
assert !(host.services.jitsi-meet.config ? externalServices);
assert lib.hasInfix ''local no_auth_placeholder = "unused"''
  host.services.prosody.virtualHosts."radmobil.casa".extraConfig;
assert lib.hasInfix
  ''{ type = "turn", host = "radmobil.casa", port = 443, transport = "tcp", username = no_auth_placeholder, password = no_auth_placeholder }''
  host.services.prosody.virtualHosts."radmobil.casa".extraConfig;
assert lib.elem "external_services" host.services.prosody.extraModules;
assert host.services.jitsi-meet.caddy.enable;
assert !host.services.jitsi-meet.nginx.enable;
assert host.services.prosody.enable && host.services.jicofo.enable;
assert host.services.jitsi-videobridge.enable;
assert host.services.caddy.virtualHosts ? "radmobil.casa";
# The Jitsi module's vhost has no scheme; the VPS proxies to mireo:80.
assert host.services.caddy.virtualHosts."radmobil.casa".hostName == "http://radmobil.casa";
assert lib.hasInfix "reverse_proxy 127.0.0.1:5280"
  host.services.caddy.virtualHosts."radmobil.casa".extraConfig;
assert host.services.jitsi-videobridge.nat.localAddress == "100.97.199.70";
assert host.services.jitsi-videobridge.nat.publicAddress == "77.68.49.160";
assert builtins.elem 10000 host.networking.firewall.interfaces."tailscale0".allowedUDPPorts;
assert lib.elem "jitsi-meet-1.0.9365" host.nixpkgs.config.permittedInsecurePackages;
# Cuddles: local password login only (Pocket-ID OIDC retired 410;
# Akkoma retired, no LDAP patch).
assert host.services.mastodon.enable;
assert !host.services.akkoma.enable;
assert host.services.mastodon.localDomain == "cuddles.jetzt";
assert host.services.mastodon.package.pname == "mastodon-glitch";
assert host.services.mastodon.extraConfig.MAX_TOOT_CHARS == "10000";
assert !(host.services.mastodon.extraConfig ? OIDC_ENABLED);
assert !(host.services.mastodon.extraConfig ? OIDC_CLIENT_ID);
assert !(host.services.mastodon.extraConfig ? ONE_CLICK_SSO_LOGIN);
assert !(host.services.mastodon.extraConfig ? LDAP_ENABLED);
assert lib.all (k: !lib.hasPrefix "LDAP_" k) (lib.attrNames host.services.mastodon.extraConfig);
assert host.services.mastodon.extraEnvFiles == [ ];
assert !(host.sops.templates ? "mastodon/oidc-env");
assert !(host.sops.templates ? "mastodon/ldap-env");
assert !(host.sops.secrets ? "mastodon/oidc-client-secret");
assert host.services.caddy.virtualHosts ? "http://cuddles.jetzt";
assert builtins.elem 80 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts;
assert host.microvm.vms ? pocket-id;
assert !(host.microvm.vms ? yammat);
assert !(self.inputs ? yammat);
assert !(host.lucy.services.sso.protectedHosts ? "yammat.home.arpa");
assert
  !lib.any (
    r: lib.elem "id.helianthus.jetzt" (lib.splitString "," r)
  ) host.services.dnsmasq.settings.host-record;
assert lib.hasInfix "-R ':25565:127.0.0.1:25567' root@gelbetasse.org"
  host.systemd.services."minecraft-tailscale-forward".serviceConfig.ExecStart;
# Minecraft idle-stop: server not autostarted, wake proxy + RCON watcher on.
assert host.lucy.services.minecraft.idleStop;
assert !(lib.elem "multi-user.target" host.systemd.services.minecraft.wantedBy);
assert lib.hasInfix "minecraft-idle.py"
  host.systemd.services.minecraft-proxy.serviceConfig.ExecStart;
assert lib.hasInfix "proxy --listen 127.0.0.1"
  host.systemd.services.minecraft-proxy.serviceConfig.ExecStart;
assert
  host.systemd.services.minecraft-proxy.serviceConfig.AmbientCapabilities == [ "CAP_NET_ADMIN" ];
assert
  host.systemd.services.minecraft-proxy.unitConfig.ConditionPathExists
  == "/home/lucy/mcserver/server.properties";
assert lib.hasInfix "watch --properties /home/lucy/mcserver/server.properties"
  host.systemd.services.minecraft-idle-watch.serviceConfig.ExecStart;
assert lib.hasInfix "--idle-minutes 10"
  host.systemd.services.minecraft-idle-watch.serviceConfig.ExecStart;
assert lib.elem "timers.target" host.systemd.timers.minecraft-idle-watch.wantedBy;
assert !(host.services.uptime-kuma-sync.monitors ? network-services-http);
assert host.services.uptime-kuma-sync.monitors.ntfy.target == "http://ntfy.home.arpa/v1/health";
# Homelab monitor set: more coverage + meaningful site groups/tags.
assert host.services.uptime-kuma-sync.monitors.attic.target == "https://attic.home.arpa/";
assert
  host.services.uptime-kuma-sync.monitors."mireo-metrics".target == "http://10.8.0.1:9100/metrics";
assert host.services.uptime-kuma-sync.monitors."mireo-metrics".tags.role == "metrics";
assert host.services.uptime-kuma-sync.monitors.jellyfin.group == "Apps";
assert host.services.uptime-kuma-sync.monitors.internet.group == "Internet";
assert host.services.uptime-kuma-sync.monitors.rustdesk-relay.group == "Remote";
assert host.services.uptime-kuma-sync.statusPage.theme == "dark";
assert host.services.uptime-kuma-sync.statusPage.showTags;
# migrations when a fresh postgres volume is paired with a stale version file.
# nixarr VM: full *arr stack in one guest, media/state on local volumes,
# all services confined to the Mullvad VPN; independent of optional /data.
assert (vm "nixarr").nixarr.enable;
assert (vm "nixarr").nixarr.mediaDir == "/media";
assert (vm "nixarr").nixarr.stateDir == "/var/lib/nixarr";
assert lib.all (s: (vm "nixarr").nixarr.${s}.enable) [
  "prowlarr"
  "sonarr"
  "radarr"
  "bazarr"
  "qbittorrent"
];
assert (vm "nixarr").nixarr.vpn.enable;
assert (vm "nixarr").services.flaresolverr.enable;
assert !(vm "nixarr").services.flaresolverr.openFirewall;
assert (vm "nixarr").services.flaresolverr.port == 8191;
assert (vm "nixarr").systemd.services.flaresolverr.environment.HOST == "127.0.0.1";
assert (vm "nixarr").systemd.services.flaresolverr.vpnConfinement.enable;
assert
  (vm "nixarr").systemd.services.flaresolverr.serviceConfig.NetworkNamespacePath == (vm "nixarr")
  .systemd.services.prowlarr.serviceConfig.NetworkNamespacePath;
assert !(builtins.elem 8191 (vm "nixarr").networking.firewall.allowedTCPPorts);
assert lib.all (mapping: mapping.from != 8191 && mapping.to != 8191)
  (vm "nixarr").vpnNamespaces.wg.portMappings;
assert lib.all (s: (vm "nixarr").nixarr.${s}.vpn.enable) [
  "prowlarr"
  "sonarr"
  "radarr"
  "bazarr"
  "qbittorrent"
];
# Caddy on mireo is the only reverse proxy: no nginx in the guest, no nixarr
# per-service nginx vhosts (VPN port mappings expose the WebUIs directly).
assert !(vm "nixarr").services.nginx.enable;
assert lib.all (s: !(vm "nixarr").nixarr.${s}.vpn.configureNginx) [
  "prowlarr"
  "sonarr"
  "radarr"
  "bazarr"
];
# networkd must only claim the QEMU tap, never the VPN veth (it would detach
# veth-wg-br from wg-br and silently break all DNATed WebUIs).
assert
  (vm "nixarr").systemd.network.networks."20-lan".matchConfig.MACAddress == "02:00:00:10:08:21";
assert !(vm "nixarr").systemd.network.networks."20-lan".matchConfig ? Type;
assert lib.hasInfix "veth-wg-br master wg-br" (vm "nixarr").systemd.services."wg-bridge-fix".script;
# wgConf is a store symlink, not a copy of the runtime secret into the store.
assert lib.hasSuffix "/wg.conf" (toString (vm "nixarr").nixarr.vpn.wgConf);
assert !(builtins.isNull (vm "nixarr").nixarr.vpn.wgConf);
# Mullvad discontinued port forwarding in 2023: no inbound ports requested.
assert (vm "nixarr").nixarr.vpn.openTcpPorts == [ ];
assert (vm "nixarr").nixarr.vpn.openUdpPorts == [ ];
# Host-side provisioning reads the sops account; /data is optional, so no
# mount condition on the provisioner or on the VM.
assert host.sops.secrets ? "mullvad/account";
assert !(host.systemd.services.mullvad-wg-conf.unitConfig ? ConditionPathIsMountPoint);
assert lib.elem "mullvad-wg-conf.service" host.systemd.services."microvm@nixarr".requires;
assert lib.hasInfix "api.mullvad.net/wg" host.systemd.services.mullvad-wg-conf.script;
# The provisioners run inside switch-to-configuration: their curls must
# be time-bounded and the units killed after a hard deadline, or a hung
# Mullvad API (HTTP 429 hang, 2027-01-01) stalls activation forever and
# deploy-rs confirmation times out mid-switch.
assert
  lib.hasInfix "--max-time 30" host.systemd.services.mullvad-wg-conf.script
  && lib.hasInfix "--retry-max-time" host.systemd.services.mullvad-wg-conf.script
  && lib.hasInfix "--max-time 30" host.systemd.services.mullvad-lan-de-conf.script
  && (host.systemd.services.mullvad-wg-conf.serviceConfig.TimeoutStartSec or "") == "120s"
  && (host.systemd.services.mullvad-lan-de-conf.serviceConfig.TimeoutStartSec or "") == "120s";
assert lib.any (
  s: s.source == "/var/lib/microvms/nixarr/wg" && s.mountPoint == "/run/secrets/nixarr" && s.readOnly
) (vm "nixarr").microvm.shares;
assert lib.all (s: !lib.hasPrefix "/data/" s.source) (vm "nixarr").microvm.shares;
assert lib.any (v: v.image == "nixarr-state.img" && v.mountPoint == "/var/lib/nixarr")
  (vm "nixarr").microvm.volumes;
assert lib.any (v: v.image == "nixarr-media.img" && v.mountPoint == "/media")
  (vm "nixarr").microvm.volumes;
# /media (qBittorrent downloads): 16G + 100G = 116G, see nixarr-microvm.nix.
assert lib.any (
  v: v.image == "nixarr-media.img" && v.mountPoint == "/media" && v.size == 118784
) (vm "nixarr").microvm.volumes;
assert lib.all (name: host.services.caddy.virtualHosts ? "http://${name}.home.arpa") [
  "prowlarr"
  "sonarr"
  "radarr"
  "bazarr"
  "qbittorrent"
];
assert !((vm "sshkeys").services.nginx.enable or false);
assert (vm "sshkeys").services.caddy.enable;
assert host.services.caddy.virtualHosts ? "https://sso.home.arpa";
assert host.environment.etc ? "homelab-portal/index.html";
assert host.services.caddy.virtualHosts ? "https://uptime-kuma.home.arpa";

# SSO gateway + native OIDC re-enabled 2027-01-01 (Pocket ID):
# oauth2-proxy in front of gateway hosts; Grafana/Mastodon/Matrix
# native OIDC; LLDAP stays for protocol logins (smolkitten/RADIUS/XMPP).
assert host.lucy.services.sso.enable;
assert !(host.services.authelia.instances ? ldap);
assert !(host.systemd.services ? authelia-ldap);
assert lib.any (name: lib.hasPrefix "oauth2-proxy-sso-" name) (lib.attrNames host.systemd.services);
assert host.sops.secrets ? "sso/oauth2-proxy-client-secret";
assert host.sops.secrets ? "grafana/oidc-client-secret";
assert host.sops.templates ? "grafana/ldap-config";
assert host.sops.templates ? "grafana/oidc-client-secret";
assert (vm "grafana").services.grafana.settings."auth.generic_oauth".enabled;
assert (vm "grafana").services.grafana.settings."auth.generic_oauth".client_id == "grafana";
# Mastodon native OIDC (client `cuddles`); secret via rendered env file.
assert host.services.mastodon.extraConfig.OIDC_ENABLED == "true";
assert host.services.mastodon.extraConfig.OIDC_CLIENT_ID == "cuddles";
assert host.sops.secrets ? "mastodon/oidc-client-secret";
assert host.sops.templates ? "mastodon/oidc-env";
# Matrix/Synapse native OIDC (client `matrix`) alongside LLDAP provider.
assert host.sops.secrets ? "matrix/oidc-client-secret";
assert lib.any (p: p.idp_id == "pocketid")
  (vm "communication").services.matrix-synapse.settings.oidc_providers;
assert (vm "grafana").services.grafana.settings."auth.ldap".enabled;
assert
  (vm "grafana").services.grafana.settings.auth.login_maximum_inactive_lifetime_duration == "30d";
assert (vm "grafana").services.grafana.settings.auth.login_maximum_lifetime_duration == "180d";
assert !((vm "grafana").services.grafana.settings.auth.disable_login or false);
assert !(vm "grafana").services.grafana.settings."auth.anonymous".enabled;
# Extended monitoring: blackbox exporter + node job for every VM,
# physical LAN devices (Freifunk, smolkitten, AP, printer, FritzBox)
# via blackbox jobs, dashboards for hosts + network devices.
assert (vm "grafana").services.prometheus.exporters.blackbox.enable;
assert (vm "grafana").services.prometheus.exporters.blackbox.port == 9115;
assert (vm "grafana").services.prometheus.retentionTime == "14d";
assert (vm "grafana").environment.etc ? "grafana-dashboards-network/hosts.json";
assert (vm "grafana").environment.etc ? "grafana-dashboards-network/network.json";
assert
  (builtins.fromJSON (vm "grafana").environment.etc."grafana-dashboards-network/hosts.json".text).uid
  == "homelab-hosts";
assert
  (builtins.fromJSON (vm "grafana").environment.etc."grafana-dashboards-network/network.json".text)
  .uid == "homelab-network";
assert
  let
    jobs = (vm "grafana").services.prometheus.scrapeConfigs;
    byName = name: lib.findFirst (c: c.job_name == name) { } jobs;
    vmsJob = byName "vms";
    icmpJob = byName "blackbox-icmp";
    tcpJob = byName "blackbox-tcp";
    httpJob = byName "blackbox-http";
    tcpTargets = lib.concatMap (s: s.targets) tcpJob.static_configs;
    inst = job: map (s: s.labels.instance) job.static_configs;
  in
  lib.all (job: byName job != { }) [
    "router"
    "hosts"
    "vms"
    "blackbox-icmp"
    "blackbox-tcp"
    "blackbox-http"
  ]
  &&
    lib.length vmsJob.static_configs
    == lib.length (lib.attrNames (builtins.removeAttrs (import ../hosts/mireo/vm-ips.nix) [ "ntfy" ]))
  && lib.all (n: builtins.elem n (inst icmpJob)) [
    "ff-bb"
    "smolkitten"
    "ap515"
    "lexmark"
    "fritzbox"
    "mireo"
    "p53"
  ]
  && lib.all (t: builtins.elem t tcpTargets) [
    "10.8.0.141:4343"
    "10.8.0.198:631"
    "10.8.0.122:2049"
    "10.8.0.122:9090"
    "10.8.0.193:22"
    "192.168.178.1:443"
  ]
  && lib.all (n: builtins.elem n (inst httpJob)) [
    "ff-bb"
    "lexmark"
    "ap515"
    "fritzbox"
    "smolkitten"
  ];
# Blackbox probe metrics are served at /probe, not /metrics (which
# only carries exporter self-metrics): without metrics_path the
# targets report up while every probe_* panel stays empty.
assert
  let
    jobs = (vm "grafana").services.prometheus.scrapeConfigs;
    byName = name: lib.findFirst (c: c.job_name == name) { } jobs;
  in
  lib.all (job: (byName job).metrics_path == "/probe") [
    "blackbox-icmp"
    "blackbox-tcp"
    "blackbox-http"
  ];
# Down-counters must count (sum of filtered ==0 values is always 0)
# and fall back to vector(0) instead of "No data" when nothing is
# down. The disk panel must not filter on mountpoint="/" fstype:
# guest roots are tmpfs (microvm.nix), only mireo has a real /.
assert
  let
    hosts =
      builtins.fromJSON
        (vm "grafana").environment.etc."grafana-dashboards-network/hosts.json".text;
    exprOf =
      title: (lib.head (lib.findFirst (p: p ? title && p.title == title) { } hosts.panels).targets).expr;
    diskTitle = "Disk % belegt je Host (Daten-Mount, sonst /)";
  in
  lib.hasPrefix "count(up{" (exprOf "Node-Targets down")
  && lib.hasInfix "or vector(0)" (exprOf "Node-Targets down")
  && lib.hasInfix "or vector(0)" (exprOf "ICMP-Ziele down")
  && lib.hasInfix "max by (host)" (exprOf diskTitle)
  && lib.hasInfix "virtiofs|ramfs" (exprOf diskTitle);
# Every microVM guest exports node metrics, scrapable only from the
# grafana guest (microvm-base.nix firewall rule).
assert lib.all (name: (vm name).services.prometheus.exporters.node.enable) (
  lib.attrNames host.microvm.vms
);
assert lib.all (
  name:
  lib.hasInfix "-s 10.8.0.2 --dport 9100 -j nixos-fw-accept" (vm name)
  .networking.firewall.extraCommands
) (lib.attrNames host.microvm.vms);
# Stable DHCP reservations for the physical scrape/probe targets.
assert lib.elem "94:e6:f7:f7:a4:95,10.8.0.176,p53" host.services.dnsmasq.settings.dhcp-host;
assert lib.elem "d0:50:99:95:7b:11,10.8.0.122,smolkitten" host.services.dnsmasq.settings.dhcp-host;
assert lib.elem "9c:8c:d8:c9:8c:ec,10.8.0.141,ap515" host.services.dnsmasq.settings.dhcp-host;
assert lib.elem "ap515.intrnl.home.arpa,ap515.home.arpa,ap515,10.8.0.141"
  host.services.dnsmasq.settings.host-record;
assert lib.hasInfix "--enable-local-auth" host.systemd.services.uptime-kuma-sync.script;
assert lib.any (
  r: lib.hasPrefix "auth.intrnl.home.arpa," r
) host.services.dnsmasq.settings.host-record;
# SSO enforcement: these names must resolve to Caddy, not to the VM IPs.
# Homepage startpage: start.home.arpa alias + generated LAN address tiles.
assert host.services.caddy.virtualHosts ? "http://start.home.arpa";
assert lib.hasInfix "start.home.arpa" (vm "dash").services.homepage-dashboard.allowedHosts;
assert lib.any (group: group ? "LAN addresses") (vm "dash").services.homepage-dashboard.services;
# Dashboard navigation follows the deployed stack, never disabled placeholder VMs.
assert lib.all (name: dashboardTiles.${name}.href == "https://${lib.toLower name}.home.arpa/") [
  "Sonarr"
  "Radarr"
  "Prowlarr"
  "Bazarr"
  "qBittorrent"
];
assert dashboardTiles.Mastodon.href == "https://cuddles.jetzt/";
assert dashboardTiles.Jitsi.href == "https://radmobil.casa/";
assert dashboardTiles.Paperless.href == "https://paperless.home.arpa/";
assert lib.all
  (
    name:
    builtins.hasAttr name dashboardTiles == builtins.hasAttr name communicationLinks
    && (
      !(builtins.hasAttr name communicationLinks)
      || dashboardTiles.${name}.href == communicationLinks.${name}
    )
  )
  [
    "Matrix"
    "Mumble"
  ];
assert dashboardTiles.Status.href == "https://uptime-kuma.home.arpa/status/homelab";
assert dashboardTiles."Pocket ID".href == "https://id.helianthus.jetzt/";
assert dashboardTiles."pocket-id.home.arpa".href == "https://pocket-id.home.arpa/";
assert lib.all (name: !(builtins.hasAttr name dashboardTiles)) [
  "Nextcloud"
  "Syncthing"
  "Woodpecker"
  "Pocket-ID"
  "Yammat"
];
# LAN inventory keeps reserved IPs, but only real WebUIs have links.
assert lib.all (name: !(dashboardTiles."${name}.home.arpa" ? href)) [
  "ntp"
  "woodpecker"
];
assert lib.all (name: dashboardTiles.${name}.href == "https://${name}/") (
  lib.attrNames (web.gateway // web.native)
);
assert lib.all (
  tile:
  !lib.any (name: lib.hasPrefix "http://${name}" tile.href) (
    lib.attrNames (web.gateway // web.native)
  )
) dashboardLinks;
assert
  !lib.any (
    tile: lib.hasPrefix "http://10.8." tile.href || lib.hasPrefix "https://10.8." tile.href
  ) dashboardLinks;
# Devops guest: host strips writable-overlay whiteouts before each
# start (guest nix-gc deletions of lower paths would otherwise hide
# host-store paths from future boots — 2026-12-28 emergency-mode
# incident, see devops-microvm.nix).
assert lib.hasInfix "debugfs" (host.systemd.services."microvm@devops".preStart or "");
# Stalwart pull-backup from the gelbetasse VPS (hosts/mireo/stalwart-backup.nix):
# cold snapshot over SSH, restic repo on the host rootfs (/data is offline),
# restic password decrypted as lucy, daily persistent timer.
assert host.systemd.services.stalwart-backup.serviceConfig.User == "lucy";
assert lib.hasInfix "root@gelbetasse.org" host.systemd.services.stalwart-backup.script;
assert lib.hasInfix "systemctl stop stalwart" host.systemd.services.stalwart-backup.script;
assert lib.hasInfix "state=/var/lib/stalwart-backup" host.systemd.services.stalwart-backup.script;
assert lib.hasInfix "RESTIC_REPOSITORY=\"$state/repo\""
  host.systemd.services.stalwart-backup.script;
assert lib.hasInfix "stalwart-gelbetasse" host.systemd.services.stalwart-backup.script;
assert host.systemd.timers.stalwart-backup.timerConfig.OnCalendar == "daily";
assert host.systemd.timers.stalwart-backup.timerConfig.Persistent;
assert host.sops.secrets."backup/stalwart".owner == "lucy";
pkgs.testers.runNixOSTest {
  name = "mireo-services";
  nodes.machine =
    {
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        ../modules/nixos/attic.nix
        ../hosts/mireo/attic-cache.nix
        ../modules/nixos/registry.nix
        ../modules/nixos/ntfy.nix
        ../modules/nixos/rustdesk.nix
        ../modules/nixos/cups.nix
      ];
      virtualisation.memorySize = 2048;
      environment.systemPackages = [
        pkgs.curl
        pkgs.dig
        pkgs.attic-client
      ];
      environment.etc."attic-smoke".source = atticFixture;
      networking.hosts = dnsHosts;
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          interface = "lo";
          bind-interfaces = true;
          no-hosts = true;
          no-resolv = true;
          inherit (host.services.dnsmasq.settings) host-record cname;
        };
      };
      services.adguardhome = {
        enable = true;
        mutableSettings = false;
        settings = {
          http.address = "127.0.0.1:3000";
          dns = {
            bind_hosts = [ "127.0.0.2" ];
            port = 53;
            upstream_dns = [ "127.0.0.1" ];
            bootstrap_dns = [ "127.0.0.1" ];
            hostsfile_enabled = true;
          };
        };
      };
      services.prometheus.exporters.node = {
        enable = true;
        listenAddress = "127.0.0.1";
        inherit (host.services.prometheus.exporters.node) enabledCollectors;
      };
      services.homepage-dashboard = {
        enable = true;
        inherit (dashboard)
          allowedHosts
          listenPort
          settings
          widgets
          services
          bookmarks
          ;
      };
      lucy.services = {
        attic.enable = true;
        registry.enable = true;
        ntfy.enable = true;
        rustdesk.enable = true;
      };
      lucy.cups = {
        enable = true;
        inherit ((vm "cups").lucy.cups) extraConf;
        printers = [
          {
            name = "offline-printer";
            deviceUri = "ipp://192.0.2.1/ipp/print";
            model = "drv:///sample.drv/generic.ppd";
            isDefault = true;
          }
        ];
      };
      # Exercise privileged port binding, as both services use port 80 in
      # production. Separate loopback IPs keep this single-node fixture small.
      services.atticd.settings.listen = lib.mkForce "127.0.0.1:80";
      services.atticd.settings.api-endpoint = lib.mkForce "http://127.0.0.1/";
      services.ntfy-sh.settings.listen-http = lib.mkForce "127.0.0.2:80";
      systemd.services.test-sso-backend = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${ssoBackend}";
      };
      # Test-only signing key: exercise the legacy environment-variable migration
      # without reading or replacing any production credentials.
      systemd.services.test-attic-key = {
        before = [ "attic-secrets-setup.service" ];
        requiredBy = [ "attic-secrets-setup.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          UMask = "0077";
        };
        script = ''
          mkdir -p /run/secrets/artifacts
          printf 'ATTIC_SERVER_TOKEN_RS256_SECRET=' > /run/secrets/artifacts/attic-env
          ${pkgs.openssl}/bin/openssl genrsa -traditional 2048 2>/dev/null \
            | ${pkgs.coreutils}/bin/base64 -w0 >> /run/secrets/artifacts/attic-env
          printf '\n' >> /run/secrets/artifacts/attic-env
        '';
      };
    };
  testScript = ''
    machine.start()
    for unit in [
        "atticd.service", "attic-cache-setup.service", "docker-registry.service", "ntfy-sh.service",
        "rustdesk-signal.service", "rustdesk-relay.service", "cups.service",
        "dnsmasq.service", "adguardhome.service",
        "prometheus-node-exporter.service", "test-sso-backend.service",
        "homepage-dashboard.service"
    ]:
        machine.wait_for_unit(unit)
    for port in [80, 631, 5000, 8082, 8097, 21116, 21117]:
        machine.wait_for_open_port(port)
    with subtest("portal offers SSO only"):
        machine.succeed("${pkgs.nodejs}/bin/node ${portalTest} ${portalPage}")

    with subtest("dashboard serves current navigation"):
        import json
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8082/api/services >/dev/null")
        groups = json.loads(machine.succeed("curl -fsS http://127.0.0.1:8082/api/services"))
        tiles = {tile["name"]: tile for group in groups for tile in group["services"]}
        for name in ["Sonarr", "Radarr", "Prowlarr", "Bazarr", "qBittorrent"]:
            assert tiles[name]["href"] == f"https://{name.lower()}.home.arpa/"
        assert tiles["Mastodon"]["href"] == "https://cuddles.jetzt/"
        assert tiles["Jitsi"]["href"] == "https://radmobil.casa/"
        assert tiles["Paperless"]["href"] == "https://paperless.home.arpa/"
        communication_links = ${builtins.toJSON communicationLinks}
        for name in ["Matrix", "Mumble"]:
            assert (name in tiles) == (name in communication_links)
            if name in communication_links:
                assert tiles[name]["href"] == communication_links[name]
        assert tiles["Status"]["href"] == "https://uptime-kuma.home.arpa/status/homelab"
        assert tiles["Pocket ID"]["href"] == "https://id.helianthus.jetzt/"
        assert tiles["pocket-id.home.arpa"]["href"] == "https://pocket-id.home.arpa/"
        assert not any(name in tiles for name in [
            "Nextcloud", "Syncthing", "Woodpecker",
            "Pocket-ID", "Yammat",
        ])
        for host in ${builtins.toJSON (lib.attrNames (web.gateway // web.native))}:
            assert tiles[host]["href"] == f"https://{host}/"
        for name in ["ntp", "woodpecker"]:
            assert not tiles[f"{name}.home.arpa"].get("href")

    machine.wait_until_succeeds("curl -fsS http://127.0.0.2/v1/health")
    machine.succeed("curl -fsS http://127.0.0.1:5000/v2/")
    machine.succeed("${pkgs.cups}/bin/lpstat -p offline-printer")
    machine.succeed("curl -fsS -H 'Host: cups.home.arpa' http://127.0.0.1:631/")
    machine.succeed("curl -fsS http://127.0.0.1:9100/metrics -o /tmp/node-metrics")
    machine.succeed("grep -q '^node_systemd_unit_state' /tmp/node-metrics")
    for resolver in ["127.0.0.1", "127.0.0.2"]:
        machine.succeed(f"dig @{resolver} lexmark.home.arpa A +short | grep -Fx 10.8.0.198")
        machine.succeed(f"test -z \"$(dig @{resolver} lexmark.home.arpa AAAA +short)\"")
        for name, ip in ${builtins.toJSON serviceNames}.items():
            machine.succeed(f"dig @{resolver} {name}.home.arpa A +short | grep -Fx {ip}")
            suffix = ip.rsplit(".", 1)[1]
            machine.succeed(f"dig @{resolver} {name}.home.arpa AAAA +short | grep -Fx fd00:cafe:1::{suffix}")
    machine.succeed("test -s /data/attic/server.db")
    with subtest("Attic cache is usable and bootstrap preserves its signing key"):
        machine.succeed("curl -fsS http://127.0.0.1/homelab/nix-cache-info | grep -Fx 'StoreDir: /nix/store'")
        machine.succeed("test \"$(stat -c %a /data/attic/p53-token)\" = 600")
        machine.succeed("attic login test http://127.0.0.1/ \"$(cat /data/attic/p53-token)\"")
        machine.succeed("attic push test:homelab ${atticFixture}")
        machine.succeed("curl -fsS http://127.0.0.1/homelab/${builtins.head (lib.splitString "-" (builtins.baseNameOf atticFixture))}.narinfo | grep '^Sig: homelab:'")
        before = machine.succeed("attic cache info test:homelab 2>&1")
        machine.succeed("systemctl restart attic-cache-setup.service")
        after = machine.succeed("attic cache info test:homelab 2>&1")
        assert before == after, "bootstrap must never rotate a pinned signing key"
        machine.fail("attic cache create test:unauthorized")
        machine.fail("curl -f -X PUT -H 'Content-Type: application/json' --data '{}' http://127.0.0.1/_api/v1/cache/unauthorized")
    machine.succeed("test -d /data/registry")
    machine.succeed("test -f /data/rustdesk/id_ed25519")
    machine.succeed("grep -q '^ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=' /run/attic-secrets/server.env")
    machine.fail("systemctl is-active matrix-synapse.service")
    machine.succeed("test -z \"$(systemctl --failed --no-legend)\"")
  '';
}
