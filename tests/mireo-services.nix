{
  pkgs,
  lib,
  self,
}:
let
  host = self.nixosConfigurations.mireo.config;
  vm = name: host.microvm.vms.${name}.config.config;
  librenmsDevices =
    builtins.fromJSON
      (vm "management").environment.etc."librenms-managed-devices.json".text;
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
  ldapWeb = import ../data/network/ldap-web.nix;
  serviceNames = {
    immich = "10.8.0.1";
    music = "10.8.0.1";
    ntfy = "10.8.0.23";
    attic = "10.8.0.1";
    vpn = "10.8.0.1";
  };
  portalPage =
    pkgs.writeText "homelab-portal.html"
      host.environment.etc."homelab-portal/index.html".text;
  portalTest = pkgs.writeText "ldap-portal-test.js" ''
    const assert = require('node:assert/strict');
    const fs = require('node:fs');
    const html = fs.readFileSync(process.argv[2], 'utf8');
    assert.match(html, /LLDAP/);
    assert.doesNotMatch(html, /Pocket ID|Passkey|Login-Code|oauth2|Lokaler Login/);
    for (const app of ['netbox', 'librenms', 'uptime-kuma', 'sonarr', 'qbittorrent', 'grafana']) {
      assert.ok(html.includes('href="https://' + app + '.home.arpa/"'));
    }
    console.log('LDAP-only portal verified');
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
assert builtins.elem 8008 (vm "communication").networking.firewall.allowedTCPPorts;
assert !(builtins.elem 8448 (vm "communication").networking.firewall.allowedTCPPorts);
assert !(builtins.elem 8008 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts);
assert lib.hasInfix "reverse_proxy 10.8.0.23:8008"
  host.services.caddy.virtualHosts."http://nix2twink.gay".extraConfig;
assert (vm "communication").services.ntfy-sh.enable;
assert (vm "communication").services.ntfy-sh.settings.base-url == "http://ntfy.home.arpa";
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
assert lib.elem "lexmark.home.arpa,lexmark,10.8.0.198" host.services.dnsmasq.settings.host-record;
assert lib.elem "lexmark.home.arpa" dnsHosts."10.8.0.198";
assert !(dnsHosts ? "fd00:cafe:1::198");
assert lib.elem "option:ntp-server,10.8.0.11" host.services.dnsmasq.settings.dhcp-option;
assert (vm "ntp").services.chrony.enable;
assert !host.services.mopidy.enable;
assert !(vm "musicbox").services.music-assistant.enable;
assert (vm "musicbox").microvm.mem == 512; # RAM audit round 2 (2026-12-14)
assert lib.hasInfix "--audio-device=alsa/plughw:CARD=CODEC,DEV=0"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert lib.hasInfix "--af=lavfi=[lowshelf=f=70:w=1:g=3"
  (vm "musicbox").systemd.services.musicbox-player.serviceConfig.ExecStart;
assert builtins.elem "musicbox-player.service"
  (vm "musicbox").systemd.services.musicbox-web.requires;
assert builtins.elem "audio" (vm "musicbox").users.users.musicbox.extraGroups;
assert (vm "musicbox").microvm.devices == [ ];
assert
  (vm "musicbox").microvm.qemu.extraArgs == [
    "-device"
    "qemu-xhci,id=musicbox-usb"
    "-device"
    "usb-host,bus=musicbox-usb.0,vendorid=0x08bb,productid=0x2902"
  ];
assert (vm "musicbox").microvm.volumes == [ ];
assert lib.all (share: !(lib.hasPrefix "/data/" share.source)) (vm "musicbox").microvm.shares;
assert !(builtins.elem 8095 (vm "musicbox").networking.firewall.allowedTCPPorts);
assert lib.hasInfix "-s 10.8.0.1 --dport 8095" (vm "musicbox").networking.firewall.extraCommands;
assert lib.hasInfix "10.8.0.35:8095"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
assert lib.hasInfix "remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
assert lib.hasInfix "forward_auth"
  host.services.caddy.virtualHosts."https://music.home.arpa".extraConfig;
# Gaming VM + host GPU stack (gpu.nix): GTX 1070 time-shared between
# VFIO passthrough (gaming) and host Ollama (nvidia); gpu-switch swaps.
assert !host.microvm.vms.gaming.autostart;
assert
  (vm "gaming").microvm.qemu.extraArgs == [
    "-device"
    "vfio-pci,host=01:00.0,id=gpu0"
    "-device"
    "vfio-pci,host=01:00.1,id=gpu0audio"
  ];
assert (vm "gaming").services.sunshine.enable && (vm "gaming").programs.steam.enable;
assert lib.any (
  v: v.image == "gaming-data.img" && v.mountPoint == "/srv/games" && v.size == 65536
) (vm "gaming").microvm.volumes;
assert host.services.ollama.enable;
assert lib.hasInfix "-DCMAKE_CUDA_ARCHITECTURES='61'" host.services.ollama.package.preBuild;
assert lib.hasInfix "-DOLLAMA_LLAMA_BACKENDS=cuda_v12" host.services.ollama.package.preBuild;
assert lib.elem 11434 host.networking.firewall.interfaces.br0.allowedTCPPorts;
assert !host.services.ollama.openFirewall;
assert lib.elem "intel_iommu=on" host.boot.kernelParams;
assert lib.elem "nouveau" host.boot.blacklistedKernelModules;
assert lib.elem "vfio_pci" host.boot.kernelModules;
assert builtins.any (p: p ? name && lib.hasInfix "nvidia" p.name) host.boot.extraModulePackages;
assert lib.elem "nvidia" host.boot.initrd.kernelModules;
# RAM audit 2026-12-14: zram swap + measured VM right-sizing.
assert host.zramSwap.enable && host.zramSwap.memoryPercent == 25;
assert
  host.boot.kernel.sysctl."vm.swappiness" == 100 && host.boot.kernel.sysctl."vm.page-cluster" == 0;
assert host.lucy.services.minecraft.memory == "4G";
assert (vm "nixarr").microvm.mem == 3072;
assert (vm "communication").microvm.mem == 1024;
# RAM audit round 2 (live guest `used`, 2026-12-14): ~3.5G less QEMU
# allocation across 13 VMs (see per-spec comments in hosts/mireo/).
assert (vm "media").microvm.mem == 3072;
assert (vm "documents").microvm.mem == 1792;
assert (vm "artifacts").microvm.mem == 768;
assert (vm "dash").microvm.mem == 768;
assert (vm "fxsync").microvm.mem == 768;
assert (vm "wiki").microvm.mem == 512;
assert (vm "cups").microvm.mem == 384;
assert (vm "remote").microvm.mem == 384;
assert (vm "i2p").microvm.mem == 384;
assert (vm "lldap").microvm.mem == 384;
assert (vm "radius").microvm.mem == 256;
assert (vm "network-services").microvm.mem == 256;
# Guests: no systemd-resolved stub; ro-store virtiofsd caches metadata only.
assert !(vm "dns").services.resolved.enable;
assert lib.any (s: s.tag == "ro-store" && s.cache == "metadata") (vm "dns").microvm.shares;
assert builtins.any (
  p: p ? name && lib.hasPrefix "gpu-switch" p.name
) host.environment.systemPackages;
assert dashboardTiles."LAN-VPN".href == "https://vpn.home.arpa/";
assert host.lucy.services.sso.protectedHosts."vpn.home.arpa".allowedGroups == [ "admins" ];
assert lib.hasInfix "unix//run/lan-vpn.sock"
  host.services.caddy.virtualHosts."https://vpn.home.arpa".extraConfig;
assert host.networking.wg-quick.interfaces.wg-lan.configFile == "/var/lib/mullvad-lan/wg.conf";
assert lib.hasInfix "# Mullvad relay: nl-ams-wg-004" host.systemd.services.mullvad-lan-conf.script;
assert lib.hasInfix "se-sto-wg-001" host.systemd.services.mullvad-wg-conf.script;
assert lib.elem "mullvad-lan-conf.service" host.systemd.services.wg-quick-wg-lan.partOf;
assert !host.networking.nftables.flushRuleset;
assert lib.elem "microvm@lldap.service" host.systemd.services.authelia-ldap.after;
assert lib.elem "microvm@lldap.service" host.systemd.services.authelia-ldap.wants;
assert lib.all (
  name: name == "music.home.arpa" || (ldapWeb.gateway.${name}.loginBypassNetworks or [ ]) == [ ]
) (lib.attrNames ldapWeb.gateway);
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
# NetBox and LibreNMS share .15: dnsmasq must emit one DHCP reservation per
# IP (it aborts on duplicate dhcp-host IPs, taking LAN DNS down).
assert
  let
    reservations = host.services.dnsmasq.settings.dhcp-host;
    ips = map (r: builtins.elemAt (lib.splitString "," r) 1) reservations;
  in
  builtins.length (lib.unique ips) == builtins.length ips;
assert lib.any (
  r: lib.elem "10.8.0.15" (lib.splitString "," r)
) host.services.dnsmasq.settings.dhcp-host;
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
# Cuddles: native LDAP login (Akkoma and OIDC retired).
assert host.services.mastodon.enable;
assert !host.services.akkoma.enable;
assert host.services.mastodon.localDomain == "cuddles.jetzt";
assert host.services.mastodon.package.pname == "mastodon-glitch";
assert host.services.mastodon.extraConfig.MAX_TOOT_CHARS == "10000";
assert host.services.mastodon.extraConfig.LDAP_ENABLED == "true";
assert host.services.mastodon.extraConfig.LDAP_UID == "uid";
assert host.services.mastodon.extraConfig.OIDC_ENABLED == "false";
assert host.sops.templates ? "mastodon/ldap-env";
assert host.services.caddy.virtualHosts ? "http://cuddles.jetzt";
assert builtins.elem 80 host.networking.firewall.interfaces."tailscale0".allowedTCPPorts;
assert !(host.microvm.vms ? pocket-id);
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
assert host.services.uptime-kuma-sync.monitors.netbox.group == "Platform";
assert host.services.uptime-kuma-sync.monitors.jellyfin.group == "Apps";
assert host.services.uptime-kuma-sync.monitors.internet.group == "Internet";
assert host.services.uptime-kuma-sync.monitors.rustdesk-relay.group == "Remote";
assert host.services.uptime-kuma-sync.statusPage.theme == "dark";
assert host.services.uptime-kuma-sync.statusPage.showTags;
# Management VM: real NetBox/LibreNMS services, not the old empty stubs.
assert (vm "management").services.netbox.enable;
assert (vm "management").services.librenms.enable;
assert lib.getName (vm "management").services.netbox.package == "netbox";
# Caddy-only: no nginx anywhere, NetBox on :8000, host Caddy is the entry point.
assert !(vm "management").services.netbox.nginx.enable;
assert !(vm "management").services.nginx.enable;
assert (vm "management").services.netbox.bind == "0.0.0.0:8000";
assert (vm "management").services.caddy.enable;
# Caddy only: no nginx in the management VM, and a repair unit forces NetBox
# migrations when a fresh postgres volume is paired with a stale version file.
assert !(vm "management").services.nginx.enable;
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
assert lib.any (
  s: s.source == "/var/lib/microvms/nixarr/wg" && s.mountPoint == "/run/secrets/nixarr" && s.readOnly
) (vm "nixarr").microvm.shares;
assert lib.all (s: !lib.hasPrefix "/data/" s.source) (vm "nixarr").microvm.shares;
assert lib.any (v: v.image == "nixarr-state.img" && v.mountPoint == "/var/lib/nixarr")
  (vm "nixarr").microvm.volumes;
assert lib.any (v: v.image == "nixarr-media.img" && v.mountPoint == "/media")
  (vm "nixarr").microvm.volumes;
assert lib.all (name: host.services.caddy.virtualHosts ? "http://${name}.home.arpa") [
  "prowlarr"
  "sonarr"
  "radarr"
  "bazarr"
  "qbittorrent"
];
assert lib.hasInfix "users_token" (vm "management").systemd.services.netbox-migrate-repair.script;
assert lib.hasInfix "librenms.cache"
  (vm "management").systemd.services.librenms-migrate-repair.script;
assert lib.hasInfix "/run/netbox/ldap-bind-password"
  (vm "management").systemd.services.management-secrets-setup.script;
assert lib.hasInfix "php_fastcgi"
  (vm "management").services.caddy.virtualHosts."http://librenms.home.arpa".extraConfig;
assert lib.hasInfix "env HTTPS on"
  (vm "management").services.caddy.virtualHosts."http://librenms.home.arpa".extraConfig;
assert lib.hasInfix
  (builtins.unsafeDiscardStringContext "${(vm "management").services.librenms.finalPackage}/html")
  (vm "management").services.caddy.virtualHosts."http://librenms.home.arpa".extraConfig;
assert (vm "management").services.nginx.virtualHosts."librenms.home.arpa".forceSSL;
assert lib.hasInfix "APP_URL=https://librenms.home.arpa/"
  (vm "management").systemd.services.librenms-setup.script;
assert !((vm "sshkeys").services.nginx.enable or false);
assert (vm "sshkeys").services.caddy.enable;
assert (vm "management").services.librenms.hostname == "librenms.home.arpa";
assert host.services.caddy.virtualHosts ? "https://netbox.home.arpa";
assert host.services.caddy.virtualHosts ? "https://netbox-ldap.home.arpa";
assert host.services.caddy.virtualHosts ? "https://sso.home.arpa";
assert host.environment.etc ? "homelab-portal/index.html";
assert host.services.caddy.virtualHosts ? "https://librenms.home.arpa";
assert host.services.caddy.virtualHosts ? "https://uptime-kuma.home.arpa";

assert lib.hasInfix "root * /var/lib/netbox"
  (vm "management").services.caddy.virtualHosts."http://netbox.home.arpa".extraConfig;
assert lib.any (
  r: lib.hasPrefix "librenms.home.arpa," r
) host.services.dnsmasq.settings.host-record;
assert lib.hasInfix "/api/ipam/ip-addresses/"
  (vm "management").systemd.services.netbox-reconcile.script;
assert lib.hasInfix "Host: netbox.home.arpa"
  (vm "management").systemd.services.netbox-reconcile.script;
assert lib.hasInfix "Authorization: Bearer $token"
  (vm "management").systemd.services.netbox-reconcile.script;
assert lib.hasInfix "--retry-connrefused"
  (vm "management").systemd.services.netbox-reconcile.script;
assert lib.elem "dnsmasq.service" host.systemd.services.netbox-dhcp-sync.requires;
assert host.systemd.timers.netbox-dhcp-sync.timerConfig.OnUnitInactiveSec == "1min";
assert lib.hasInfix "dnsmasq.leases" host.systemd.services.netbox-dhcp-sync.serviceConfig.ExecStart;
assert !(lib.hasInfix "|| true" (vm "management").systemd.services.netbox-reconcile.script);
assert
  (vm "management").systemd.services.netbox-reconcile.environment.NETBOX_URL
  == "http://127.0.0.1:8000";
assert lib.elem "caddy.service" (vm "management").systemd.services.librenms-reconcile.requires;
assert lib.elem "phpfpm-librenms.service"
  (vm "management").systemd.services.librenms-reconcile.requires;
assert !(lib.elem "nginx.service" (vm "management").systemd.services.librenms-reconcile.requires);
assert lib.hasInfix "http://127.0.0.1"
  (vm "management").systemd.services.librenms-reconcile.serviceConfig.ExecStart;
assert
  !((vm "management").systemd.services.librenms-reconcile.serviceConfig.RemainAfterExit or false);
assert
  builtins.length librenmsDevices
  == 1 + builtins.length (lib.attrNames (lib.filterAttrs (_: v: v.autostart) host.microvm.vms));
assert
  builtins.length librenmsDevices
  == builtins.length (lib.unique (map (d: d.hostname) librenmsDevices));
assert lib.any (d: d.display_template == "management" && d.hostname == "10.8.0.15") librenmsDevices;
assert lib.any (d: d.display_template == "grafana" && d.hostname == "10.8.0.2") librenmsDevices;
assert lib.any (d: d.display_template == "mireo" && d.hostname == "10.8.0.1") librenmsDevices;
# LDAP is the only browser authentication source.
assert host.lucy.services.sso.enable;
assert host.services.authelia.instances.ldap.enable;
assert host.services.authelia.instances.ldap.settings.session.inactivity == "24h";
assert host.services.authelia.instances.ldap.settings.session.expiration == "7d";
assert !(host.services.authelia.instances.ldap.settings ? identity_providers);
assert !lib.any (name: lib.hasPrefix "oauth2-proxy" name) (lib.attrNames host.systemd.services);
assert !(host.sops.secrets ? "sso/oauth2-proxy-client-secret");
assert !(host.sops.secrets ? "grafana/oidc-client-secret");
assert (vm "grafana").services.grafana.settings.auth.disable_login;
assert (vm "grafana").services.grafana.settings."auth.ldap".enabled;
assert !(vm "grafana").services.grafana.settings."auth.anonymous".enabled;
assert
  (vm "management").services.netbox.settings.REMOTE_AUTH_BACKEND == [
    "netbox.authentication.LDAPBackend"
  ];
assert (vm "management").services.netbox.ldapConfigFile != null;
assert lib.hasInfix "ldap://10.8.0.12:3890" (
  builtins.readFile (vm "management").services.netbox.ldapConfigFile
);
assert (vm "management").services.librenms.settings.auth_mechanism == "ldap";
assert (vm "management").services.librenms.settings."auth_ldap_groups".admins.roles == [ "admin" ];
assert host.sops.templates ? "management/lldap-bind-password";
assert lib.any (
  s:
  s.source == "/run/secrets/rendered/management" && s.mountPoint == "/run/secrets/management-rendered"
) (vm "management").microvm.shares;
assert (vm "management").services.librenms.poolConfig.pm == "dynamic";
assert lib.hasInfix "--disable-local-auth" host.systemd.services.uptime-kuma-sync.script;
assert lib.any (r: lib.hasPrefix "auth.home.arpa," r) host.services.dnsmasq.settings.host-record;
# SSO enforcement: these names must resolve to Caddy, not to the VM IPs.
assert lib.all
  (
    name:
    lib.any (
      r: lib.hasPrefix "${name}.home.arpa,${name},10.8.0.1," r
    ) host.services.dnsmasq.settings.host-record
  )
  [
    "uptime-kuma"
    "netbox"
    "librenms"
    "grafana"
    "sonarr"
    "qbittorrent"
  ];
assert lib.elem "netbox.home.arpa" (vm "management").services.netbox.settings.ALLOWED_HOSTS;
assert !(vm "management").services.netbox.settings.REMOTE_AUTH_ENABLED;
assert (vm "management").services.librenms.settings.auth_mechanism == "ldap";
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
assert dashboardTiles.Immich.href == "https://immich.home.arpa/";
assert dashboardTiles."immich.home.arpa".href == "https://immich.home.arpa/";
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
assert lib.all (name: !(builtins.hasAttr name dashboardTiles)) [
  "Nextcloud"
  "Syncthing"
  "Woodpecker"
  "Pocket-ID"
  "Yammat"
  "pocket-id.home.arpa"
];
# LAN inventory keeps reserved IPs, but only real WebUIs have links.
assert lib.all (name: !(dashboardTiles."${name}.home.arpa" ? href)) [
  "ntp"
  "nextcloud"
  "syncthing"
  "woodpecker"
];
assert lib.all (name: dashboardTiles.${name}.href == "https://${name}/") (
  lib.attrNames (ldapWeb.gateway // ldapWeb.native)
);
assert lib.all (
  tile:
  !lib.any (name: lib.hasPrefix "http://${name}" tile.href) (
    lib.attrNames (ldapWeb.gateway // ldapWeb.native)
  )
) dashboardLinks;
assert
  !lib.any (
    tile: lib.hasPrefix "http://10.8." tile.href || lib.hasPrefix "https://10.8." tile.href
  ) dashboardLinks;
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
        ../modules/nixos/lucy-services.nix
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
      networking.interfaces.lo.ipv4.addresses = [
        {
          address = (import ../hosts/mireo/vm-ips.nix).lldap;
          prefixLength = 32;
        }
        {
          address = (import ../hosts/mireo/vm-ips.nix).netbox;
          prefixLength = 32;
        }
      ];
      systemd.services.test-ldap-wait = {
        inherit (host.systemd.services.authelia-ldap) preStart;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.coreutils}/bin/touch /run/test-ldap-started";
          RemainAfterExit = true;
        };
      };
      systemd.services.test-ldap-listener.serviceConfig.ExecStart =
        "${pkgs.python3}/bin/python3 -m http.server 3890 --bind ${(import ../hosts/mireo/vm-ips.nix).lldap}";
      systemd.services.test-dhcp-sync.serviceConfig = {
        inherit (host.systemd.services.netbox-dhcp-sync.serviceConfig) Type ExecCondition;
        ExecStart = "${pkgs.coreutils}/bin/touch /run/test-dhcp-synced";
      };
      systemd.timers.test-dhcp-sync.timerConfig = host.systemd.timers.netbox-dhcp-sync.timerConfig // {
        OnBootSec = "1s";
        OnUnitInactiveSec = "2s";
      };
      systemd.services.test-netbox-listener.serviceConfig.ExecStart =
        "${pkgs.python3}/bin/python3 -m http.server 8000 --bind ${(import ../hosts/mireo/vm-ips.nix).netbox} --directory ${pkgs.writeTextDir "login/index.html" "NetBox fixture"}";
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
    with subtest("portal offers LDAP only"):
        machine.succeed("${pkgs.nodejs}/bin/node ${portalTest} ${portalPage}")
    with subtest("Authelia waits for the LDAP socket after the guest starts"):
        machine.succeed("systemctl start --no-block test-ldap-wait")
        machine.wait_until_succeeds("systemctl show -p SubState --value test-ldap-wait | grep -Fx start-pre")
        machine.fail("test -e /run/test-ldap-started")
        machine.succeed("systemctl start test-ldap-listener")
        machine.wait_for_unit("test-ldap-wait.service")
        machine.succeed("test -e /run/test-ldap-started")
    with subtest("DHCP lease reconciliation"):
        machine.succeed("NETBOX_DHCP_SCRIPT=${../scripts/netbox-dhcp-sync.py} ${pkgs.python3}/bin/python3 ${./test_netbox_dhcp.py}")
    with subtest("DHCP sync skips an offline NetBox and the timer retries"):
        machine.succeed("systemctl start test-dhcp-sync.timer")
        machine.wait_until_succeeds("journalctl -u test-dhcp-sync --no-pager | grep -F 'deferring DHCP sync'")
        machine.fail("test -e /run/test-dhcp-synced")
        machine.fail("systemctl is-failed --quiet test-dhcp-sync")
        machine.succeed("systemctl start test-netbox-listener")
        machine.wait_until_succeeds("test -e /run/test-dhcp-synced")
    with subtest("LibreNMS device reconciliation"):
        machine.succeed("LIBRENMS_RECONCILE_SCRIPT=${../scripts/librenms-reconcile.py} ${pkgs.python3}/bin/python3 ${./test_librenms_reconcile.py}")

    with subtest("dashboard serves current navigation"):
        import json
        machine.wait_until_succeeds("curl -fsS http://127.0.0.1:8082/api/services >/dev/null")
        groups = json.loads(machine.succeed("curl -fsS http://127.0.0.1:8082/api/services"))
        tiles = {tile["name"]: tile for group in groups for tile in group["services"]}
        for name in ["Sonarr", "Radarr", "Prowlarr", "Bazarr", "qBittorrent"]:
            assert tiles[name]["href"] == f"https://{name.lower()}.home.arpa/"
        assert tiles["Mastodon"]["href"] == "https://cuddles.jetzt/"
        assert tiles["Immich"]["href"] == "https://immich.home.arpa/"
        assert tiles["immich.home.arpa"]["href"] == "https://immich.home.arpa/"
        assert tiles["Jitsi"]["href"] == "https://radmobil.casa/"
        assert tiles["Paperless"]["href"] == "https://paperless.home.arpa/"
        communication_links = ${builtins.toJSON communicationLinks}
        for name in ["Matrix", "Mumble"]:
            assert (name in tiles) == (name in communication_links)
            if name in communication_links:
                assert tiles[name]["href"] == communication_links[name]
        assert tiles["Status"]["href"] == "https://uptime-kuma.home.arpa/status/homelab"
        assert not any(name in tiles for name in [
            "Nextcloud", "Syncthing", "Woodpecker",
            "Pocket-ID", "Yammat", "pocket-id.home.arpa",
        ])
        for host in ${builtins.toJSON (lib.attrNames (ldapWeb.gateway // ldapWeb.native))}:
            assert tiles[host]["href"] == f"https://{host}/"
        for name in ["ntp", "nextcloud", "syncthing", "woodpecker"]:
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
