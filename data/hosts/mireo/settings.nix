{
  config,
  lib,
  pkgs,
  ...
}:
let
  certs = import ../../../lib/certs.nix;
  elementWeb = pkgs.element-web.override {
    conf = {
      default_server_config."m.homeserver" = {
        base_url = "https://nix2twink.gay";
        server_name = "nix2twink.gay";
      };
      brand = "nix2twink.gay";
      default_theme = "dark";
      disable_custom_urls = true;
      disable_guests = true;
      disable_3pid_login = true;
      show_labs_settings = false;
    };
  };
in
{
  lucy.base.enable = true;
  lucy.base.isServer = true;
  # All owner keys: 5× github.com/flakesonnix.keys + p53-local omen key
  # + helianthus deploy key. Same set on every host with SSH.
  lucy.base.sshKey = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOgPFwTysg5vOZ77Zqo9AehacYvO4iTm/T4QTy7MtfD2"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAT5LcBzQCMfPyq0t29vGjz6UCcTXKZWROmUy82A0lrS"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAzrW5cHMre50s8jFSbG6Yzg2TlQkKNQ59qRejIRUM0T"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSg7uG+/7pn6biGGzHTynH7FZUu0YzhfurY0L5GW7Di"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINMermWS2Yxd5lthm6QpCxooP08ppv2+MJxYbHhoBYCz"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOppWJbYYY/Uwy2x4fb5RUUW+VLzLkRODyiha6QRM/tW lucy@omen"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFrxXlvevZfbBd5Ey07hahyXQYrDjk/0I7mrERillcHZ helianthus@nixos"
  ];

  # --- sops-nix service secrets ---
  # Prerequisite: age key deployed at /etc/sops/age/keys.txt BEFORE first
  # activation with this enabled, or activation fails. See the secrets page in hosts/mireo/wiki-pages/.
  # Rollback: set enable = false and redeploy.
  lucy.secrets = {
    enable = true;
    sopsFile = ../../../hosts/mireo/secrets.yaml;
  };

  # Wildcard TLS (home.arpa + *.home.arpa) signed by the existing CA.
  lucy.wildcard.enable = true;

  networking.hostName = "mireo";
  networking.networkmanager.enable = lib.mkForce false;
  networking.useNetworkd = true;

  # mireo is the router — it must NEVER suspend. Two spurious sleep-key
  # presses (2026-12-26 13:10, 2027-01-01 00:43, logind "Suspend key
  # pressed short") sent it into S3; after the 2027-01-01 resume the
  # r8169 WAN nic (enp3s0, RTL8125) never renegotiated its link
  # (NO-CARRIER), killing WAN/DNS-upstream/Tailscale until a physical
  # intervention. The Dec 26 resume recovered on its own in 3s — flaky
  # r8169 resume either way, so remove the trigger entirely.
  services.logind.settings.Login = {
    HandleSleepKey = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
    HandleLidSwitch = "ignore";
    IdleAction = "ignore";
  };
  systemd.units = {
    "sleep.target".enable = false;
    "suspend.target".enable = false;
    "hibernate.target".enable = false;
    "hybrid-sleep.target".enable = false;
  };

  systemd.network.enable = true;
  # FritzBox IPv6 (Diagnose 2026-10-10, live auf mireo verifiziert):
  #   WAN-GUAs kommen per SLAAC (2a02:3102:4ce0:6700::/64, wechselt bei
  #   Reconnects) + FritzBox-ULA (fd0b:f7ef:4ed5::/64). Der DHCPv6-Client
  #   (IA_NA + IA_PD, s.u.) bekommt KEINE Antwort: /var/lib/systemd/network
  #   bleibt leer, kein Lease — d.h. Entweder FritzBox-DHCPv6-Server aus
  #   oder keine PD. Erledigt 2026-12-25: DHCPv6-Server + PD in der
  #   FritzBox-UI an, dazu Export-Patch auf /56 (s. lucy.services.fritzbox
  #   unten). Seitdem bekommt br0 automatisch ein GUA-/64 aus der PD
  #   (s.u.) und dnsmasq kündigt es per RA an (constructor:br0).
  # WAN läuft daneben mit statischem IPv4. No IPv6SendRA in networkd —
  # dnsmasq owns RA.
  # NOTE: br0 has IPv6Forwarding=true, which flips net.ipv6.conf.all.forwarding
  # to router mode. Under forwarding the kernel ignores RAs with accept_ra=1,
  # so WAN lives purely on SLAAC (renewed by FritzBox RAs). IPv4, ULA,
  # DHCPv4/DNS on br0 are unaffected either way.
  # Match by MAC: interface names shift with PCI enumeration (SAS card
  # at 01:00.0 present: RTL8125 = enp4s0, absent: enp3s0). Name-based
  # matching silently dropped WAN+LAN on 2026-12-25 when the card died.
  # The .link files pin stable names by MAC (wan0/lan0/lan1/lan2) so
  # name-based consumers (nftables, firewall, fritzbox serving below)
  # get one name instead of both enumeration variants. Renames happen
  # in udev at device appearance — effective on boot only. The rules
  # below therefore match the pinned name AND both pre-reboot
  # enumeration names ({ "wan0", "enp3s0", "enp4s0" }): a switch before
  # the reboot keeps working, after it the enp names are dead strings
  # that simply never match (wan0-only rules were dead until reboot
  # and killed LAN NAT on the 2027-01-01 deploy).
  systemd.network.links."10-wan" = {
    matchConfig.MACAddress = "90:de:80:b7:77:97";
    linkConfig.Name = "wan0";
  };
  systemd.network.links."20-lan-onboard" = {
    matchConfig.MACAddress = "4c:ed:fb:3c:aa:88";
    linkConfig.Name = "lan0";
  };
  systemd.network.links."21-lan-x550-f0" = {
    matchConfig.MACAddress = "3c:ec:ef:28:0a:8a";
    linkConfig.Name = "lan1";
  };
  systemd.network.links."22-lan-x550-f1" = {
    matchConfig.MACAddress = "3c:ec:ef:28:0a:8b";
    linkConfig.Name = "lan2";
  };
  systemd.network.networks."10-wan" = {
    matchConfig.MACAddress = "90:de:80:b7:77:97";
    address = [ "192.168.178.25/24" ];
    routes = [
      {
        Gateway = "192.168.178.1";
      }
    ];
    networkConfig = {
      DNS = [
        "9.9.9.9"
        "1.1.1.1"
      ];
      IPv6AcceptRA = true;
      DHCP = "ipv6";
      DHCPPrefixDelegation = true;
    };
    # :self makes this link the PD consumer and solicits immediately
    # (no RA needed). br0 assigns a subnet via :auto (see there), so
    # no interface name is pinned anywhere in the PD path.
    dhcpPrefixDelegationConfig = {
      UplinkInterface = ":self";
    };
  };
  # LAN ports: onboard + X550 f0/f1 all join br0 untagged. X550 f0
  # is the AP515 uplink leg (native VLAN 1/homelab, see the trunk
  # in services.nix); the Freifunk VLAN-40 leg switches inside the
  # AP to its second port, so no mireo VLAN patch exists here.
  systemd.network.networks."20-lan-onboard" = {
    matchConfig.MACAddress = "4c:ed:fb:3c:aa:88";
    networkConfig.Bridge = "br0";
  };
  systemd.network.networks."21-lan-x550-f0" = {
    matchConfig.MACAddress = "3c:ec:ef:28:0a:8a";
    networkConfig.Bridge = "br0";
  };
  systemd.network.networks."22-lan-x550-f1" = {
    matchConfig.MACAddress = "3c:ec:ef:28:0a:8b";
    networkConfig.Bridge = "br0";
  };
  systemd.network.netdevs."30-br0" = {
    netdevConfig = {
      Kind = "bridge";
      Name = "br0";
    };
  };
  systemd.network.networks."30-br0" = {
    matchConfig.Name = "br0";
    # Static ULA = das stabile LAN-v6 (DNS-AAAA + DHCPv6 bauen darauf).
    # Ein FritzBox-PD-GUA landet hier automatisch daneben, sobald die
    # FritzBox delegiert (s. WAN-Kommentar); dnsmasq kündigt dann beide
    # Präfixe per RA an (constructor:br0). HE routed LAN entfernt
    # 2026-10-10 (VPS-unabhängiges v6 via NAT66, s.u.).
    address = [
      "10.8.0.1/24"
      "fd00:cafe:1::1/64"
    ];
    networkConfig = {
      ConfigureWithoutCarrier = true;
      IPv6AcceptRA = false;
      LinkLocalAddressing = "ipv6";
      # Router mode for the delegated GUA (also flips all.forwarding, which is
      # what routes LAN<->WAN v6; firewall filterForward is off by default).
      IPv6Forwarding = true;
      # Take a /64 from the WAN delegation (Assign=yes by default, EUI-64).
      # No UplinkInterface here: :auto assigns from the first ready PD
      # lease (the MAC-matched WAN above, :self), which survives the
      # enp3s0/enp4s0 enumeration shift when the SAS card returns.
      # FritzBox IA_PD delegation was enabled 2026-12-25.
      # Announce is inert here (upstream requests PD, no networkd SendRA).
      DHCPPrefixDelegation = true;
    };
  };

  # --- FRITZ!Box IPv6 PD (declarative, modules/nixos/fritzbox.nix) ---
  # The /56 request above only works because the box's ipv6{} stanza
  # was hand-patched on 2026-12-25 (export edit: dpcpv6_default_pdlen
  # 62->56, dhcpv6c_use_wanted_prefixlen no->yes, wanted 62->56, CRC
  # fixed, re-imported). This declaration makes that patch Nix-owned:
  # fritzbox-apply (boot + 30min timer, TR-064) fetches the live
  # export, re-applies the stanza on drift and re-imports (box
  # reboots on import; conforming box = read-only check). Prerequisite
  # BEFORE the first deploy with this enabled: sops keys
  # fritzbox/password (TR-064 user pw, must match the box) and
  # fritzbox/export-password (freely chosen transfer pw) in
  # hosts/mireo/secrets.yaml -- activation fails loudly without them.
  lucy.services.fritzbox = {
    enable = true;
    # TR-064 user on the box + this host's WAN-side serve address and
    # the WAN interfaces the import file is served on (nixhearth
    # module requires these explicitly; no homelab defaults there).
    username = "fritz2272";
    serveAddress = "192.168.178.25";
    serveInterfaces = [
      "wan0"
      "enp3s0"
      "enp4s0"
    ]; # wan0 only post-reboot; enp3s0/enp4s0 cover the pre-rename switch
    ipv6.prefixLength = 56;
  };

  # NAT v4 lives in the nftables nat-lan table below, not
  # networking.nat: externalInterface is name-based; the WAN nic is
  # pinned to wan0 by MAC in the .link above. The old nixos-nat rule
  # silently stopped masquerading LAN traffic on 2026-12-25 when the
  # card dropped off the bus. The name sets below list the predictable
  # PCI names (enp3s0 without / enp4s0 with the SAS card at 01:00.0)
  # next to wan0: .link renames only take effect at boot / device
  # appearance, so after a switch without reboot (2027-01-01) the nic
  # still answers to enp3s0 and a wan0-only rule never matches — LAN
  # internet dead until the next reboot.

  # --- NAT66 outbound (primärer v6-Egress, VPS-unabhängig) ---
  # Masquerade LAN ULA behind whatever GUA is currently on the WAN nic.
  # Prefix-change-proof (no hardcoded GUA). Falls FritzBox-PD je landet,
  # geht das delegierte GUA nativ raus (längeres Präfix schlägt NAT), ULA
  # bleibt per NAT66 erreichbar. Native nftables (networking.nat is v4-only).
  # NOTE: br0's IPv6Forwarding only flips the per-link flag — LAN→WAN
  # forward needs all.forwarding=1 (was 0, v6 egress dead, 2026-09-14).
  boot.kernel.sysctl."net.ipv6.conf.all.forwarding" = 1;
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
  networking.nftables.enable = true;
  # wan0 = WAN nic pinned by MAC (see .link above); the enp* names
  # cover the pre-reboot window after a switch (see NAT comment above).
  networking.nftables.tables.nat-lan = {
    family = "ip";
    content = ''
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        iifname "br0" oifname { "wan0", "enp3s0", "enp4s0" } masquerade
      }
    '';
  };
  networking.nftables.tables.nat66 = {
    family = "ip6";
    content = ''
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname { "wan0", "enp3s0", "enp4s0" } ip6 saddr fd00:cafe:1::/64 masquerade
      }
    '';
  };
  # FritzBox UI guard: homelab-LAN clients must go through the
  # ldap-guard Caddy vhost (fritz.home.arpa below), not straight to
  # the box. mireo's own proxy traffic originates on the WAN iface
  # (iifname wan0), so it is unaffected. The box's own local login
  # remains the second stage. IPv6: only the stable generated ULA
  # (/64 from the export) is dropped; the GUA prefix rotates on
  # reconnect — reaching the UI via a guessed GUA still hits the
  # box login, and fritz.home.arpa never resolves to it.
  networking.nftables.tables.fritz-ui-deny = {
    family = "ip";
    content = ''
      chain forward {
        type filter hook forward priority 0; policy accept;
        iifname "br0" ip daddr 192.168.178.1 tcp dport { 80, 443 } drop
      }
    '';
  };
  networking.nftables.tables.fritz-ui-deny6 = {
    family = "ip6";
    content = ''
      chain forward {
        type filter hook forward priority 0; policy accept;
        iifname "br0" ip6 daddr fd0b:f7ef:4ed5::/64 tcp dport { 80, 443 } drop
      }
    '';
  };

  networking.firewall.trustedInterfaces = [ "br0" ];
  # 19999 removed with netdata (dropped 2026-09-16); 9090 untouched.
  networking.firewall.interfaces.br0.allowedTCPPorts = [ 9090 ];
  # Tvheadend SAT>IP/IPTV RTP from the FritzBox: RTSP SETUP/PLAY answers
  # 200, but the UDP media flow to Tvheadend's ephemeral client ports is
  # a new inbound flow on the WAN iface (no conntrack state from TCP)
  # and hit the default deny — verified live (PLAY 200, 0 RTP packets;
  # DNS control replies pass via conntrack). Source-restricted to the
  # box on wan0 (pinned by MAC, see .link above).
  networking.firewall.extraInputRules = ''
    iifname { "wan0", "enp3s0", "enp4s0" } ip saddr 192.168.178.1 udp dport 10000-65535 accept
  '';

  # --- Transparent LAN :80 → Caddy (nftables REDIRECT) ---
  # Diagnose 2026-09-15: *.home.arpa löst DIREKT auf die VM-IPs auf
  # (dnsmasq host-records; AdGuard filtert davor, gleiche Namen), der Traffic geht
  # (VM-Firewalls droppen :80) — die Caddy-VHosts bekamen nie Traffic.
  # Deshalb wird LAN-HTTP an LAN-Ziele transparent auf Caddy (:80)
  # umgebogen; der Host-Header bleibt erhalten, Caddy routet per Name.
  # Scope: nur br0-Eingang, nur Ziele in 10.8.0.0/24 (Internet-Traffic
  # unberührt). Ausnahme 10.8.0.7 (sshkeys serviert :80 nativ).
  # Ping/SSH/DNS-Verhalten ändert sich nicht (nur TCP/80).
  # Diagnose 2026-09-16: Regel feuerte NIE — p53/VMs sind L2-benachbart
  # (gleiche Bridge), bridged Traffic umgeht `ip`-nftables ohne
  # br_netfilter (Modul war nicht geladen, keine /proc/sys/net/bridge/*).
  # br_netfilter unten lädt es + schaltet den L3-Pfad an; FORWARD-Policy
  # ist accept, daher bleibt LAN-Verkehr unbehelligt (nur conntrack mehr).
  # Ohne das Modul landeten Browser (v4+v6) direkt auf VM-:80 im Drop.
  boot.kernelModules = [ "br_netfilter" ];
  boot.kernel.sysctl = {
    "net.bridge.bridge-nf-call-iptables" = 1;
    "net.bridge.bridge-nf-call-ip6tables" = 1;
    # zram tuning (below): prefer compressing to RAM over keeping cold
    # anonymous pages resident; page-cluster=0 = no swap readahead
    # bursts for the compressed device.
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
  };
  # Compressed RAM swap: mireo has no disk swap, and host+VMs commit
  # ~27G of 31.5G. Under pressure the kernel compresses cold anonymous
  # pages into zram instead of OOM-killing a service or VM.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 25;
    priority = 100;
  };
  # Minecraft heap 6G -> 4G (RAM audit 2026-12-14): the Aikar unit runs
  # -Xms=-Xmx pre-touched, so the cap is resident 24/7 even with zero
  # players (idle-stop watcher needs manual RCON, see services.nix).
  # 20 max players / sim-distance 10 / 1.5G world fits in 4G; on-failure
  # restart covers a surprise OOM. Merge-only: enable/etc stay in
  # data/hosts/mireo/services.nix.
  lucy.services.minecraft.memory = "4G";
  networking.nftables.tables.lan-http-redirect = {
    family = "ip";
    content = ''
      chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "br0" tcp dport 80 ip daddr 10.8.0.0/24 ip daddr != 10.8.0.7 redirect to :80
      }
    '';
  };
  # v6-Gegenstück (ULA): ohne ihn hängt der Browser im Happy-Eyeballs-
  # Verlierer (VM-:80 gedroppt), statt über Caddy zu gehen. Ausnahme
  # fd00:cafe:1::7 = sshkeys (ULA-Mirror von .7, serviert :80 nativ).
  networking.nftables.tables.lan-http-redirect6 = {
    family = "ip6";
    content = ''
      chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "br0" tcp dport 80 ip6 daddr fd00:cafe:1::/64 ip6 daddr != fd00:cafe:1::7 redirect to :80
      }
    '';
  };

  # --- authdns DNAT: authoritative DNS guest (.41) reachability ---
  # (1) gelbetasse VPS (Tailscale 100.112.227.34) pulls AXFR + receives
  #     NOTIFY via tailscale0 — source-pinned so TS clients keep using
  #     host dnsmasq on 100.97.199.70:53. (2) WAN side: FritzBox
  #     forwards public 53/tcp+udp to this host (.25); DNAT on to the
  #     guest. The FritzBox Freigabe is a manual UI step (cutover, see
  #     hosts/mireo/authdns-microvm.nix) — dormant until then. Knot is
  #     authoritative-only (no recursion), so the WAN rule is safe.
  networking.nftables.tables.authdns-dnat = {
    family = "ip";
    content = ''
      chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "tailscale0" ip saddr 100.112.227.34 meta l4proto { tcp, udp } th dport 53 dnat to 10.8.0.41
        iifname { "wan0", "enp3s0", "enp4s0" } meta l4proto { tcp, udp } th dport 53 dnat to 10.8.0.41
      }
    '';
  };

  # --- USB audio interface (host ALSA, no VM) ---
  # Behringer Xenyx 302USB (TI PCM2902, 08bb:2902): default ALSA nodes
  # are already root:audio. No manual udev rule needed. (Host MPD was
  # replaced by the musicbox VM; the mixer path is retained for the
  # host's audio group members.)

  # --- libvirtd (virt-manager remote target, Weg A) ---
  # Desktop-Client (p53) verbindet via qemu+ssh://root@10.8.0.1/system.
  # microVMs (microvm.nix, systemd microvm@*) bleiben daneben bestehen und
  # erscheinen NICHT in virt-manager (andere Tech) — GUI nur für neue
  # libvirt-Gäste. Bridge br0 nutzen (NICHT virbr0/default-Netz): br0 ist
  # bereits trusted + dnsmasq/DNS vorhanden. IPs statisch ausserhalb
  # DHCP-Range (10.8.0.100-.199) wählen + in hosts/mireo/vm-ips.nix eintragen.
  # Risiko: libvirt 12.4 secrets-encryption-key/TPM-Bug (243/CREDENTIALS).
  # Recovery: rm /var/lib/libvirt/secrets/secrets-encryption-key + reboot.
  # deploy-rs nutzt switch-to-configuration direkt (toleranter als
  # nixos-rebuild-ng strict exit 4).
  virtualisation.libvirtd = {
    enable = true;
    onBoot = "ignore";
    onShutdown = "shutdown";
    allowedBridges = [ "br0" ];
    # swtpm emulator for the Windows 11 guest (TPM 2.0); mireo has no
    # physical TPM. p53 precedent: data/hosts/p53/settings.nix.
    qemu.swtpm.enable = true;
    qemu.vhostUserPackages = with pkgs; [ virtiofsd ];
  };

  # lucy darf libvirt ohne Polkit-Agent verwalten (headless Server).
  # Diagnose 2026-09-14: qemu+ssh://lucy@10.8.0.1/system starb mit
  # "authentication unavailable: no polkit agent available to authenticate
  # action 'org.libvirt.unix.manage'". root geht auch ohne Regel.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.libvirt.unix.manage" && subject.user == "lucy") {
        return polkit.Result.YES;
      }
    });
  '';

  # --- dnsmasq: DHCP + DNS for LAN (br0) ---
  # DNS from a single shared map (hosts/mireo/vm-ips.nix): the same
  # file feeds the microVM specs, so declare a VM IP once and its
  # intrnl.home.arpa names appear automatically (home.arpa alias kept
  # for service names). Plus mireo itself.
  # DHCP clients resolve via their lease names.
  # NOTE (2026-10-04): dnsmasq stays authoritative for LAN DHCP+DNS.
  # AdGuard Home (dns VM, 10.8.0.30) is only a filtering frontend
  # (blocklists) — DHCP advertises it first, host second as fallback.
  services.dnsmasq =
    let
      lanDomain = "intrnl.home.arpa";
      vmIps = import ../../../hosts/mireo/vm-ips.nix;
      nixarrIp = vmIps.nixarr;
      staticHosts =
        vmIps
        // {
          mireo = "10.8.0.1";
          # SSO login portal (host service, not a VM).
          auth = "10.8.0.1";
          # Native entry points and the old portal aliases.
          "uptime-kuma" = "10.8.0.1";
          # Central SSO login directory.
          sso = "10.8.0.1";
          # LAN inventory WebUI (host service, loopback behind Caddy).
          netwatch = "10.8.0.1";
          # Kabel-TV WebUI (host service, loopback behind Caddy+ldap-guard).
          tv = "10.8.0.1";
          # Telefonanlage WebUI/WebSIP (host service, loopback behind
          # Caddy+ldap-guard; /ws proxied to Asterisk, see Caddy below).
          phone = "10.8.0.1";
          # FRITZ!Box UI (host Caddy + ldap-guard front, proxy to the box).
          fritz = "10.8.0.1";
          # TLS terminates on the host, not on the Sync guest (.31).
          fxsync = "10.8.0.1";
          attic = "10.8.0.1";
          # wiki/paperless: ldap-guard forward_auth on host Caddy mints
          # the Remote-* headers their guests trust.
          wiki = "10.8.0.1";
          paperless = "10.8.0.1";
          # openclaw: same host-terminated pattern (Caddy + ldap-guard).
          openclaw = "10.8.0.1";
          # Static apt repo for the public lucy-ca .deb (host Caddy vhost).
          apt = "10.8.0.1";
          music = "10.8.0.1";
          # These services share guests; their reserved standalone IPs are unused.
          ntfy = vmIps.matrix;
          # Woodpecker LAN entry terminates on host Caddy (vhost below),
          # like pocket-id — direct guest DNS would bypass it.
          woodpecker = "10.8.0.1";
          # nixarr apps share one guest; give each WebUI its own name so mireo's
          # Caddy can route by host header instead of fragile URL subpaths.
          pocket-id = "10.8.0.1"; # Pocket ID UI/issuer alias; Caddy proxies to the pocket-id guest (:1411)
          nixarr = nixarrIp;
          prowlarr = nixarrIp;
          sonarr = nixarrIp;
          radarr = nixarrIp;
          bazarr = nixarrIp;
          qbittorrent = nixarrIp;
        }
        // lib.genAttrs (map (host: lib.removeSuffix ".home.arpa" host) (
          let
            web = import ../../network/sso-web.nix;
          in
          lib.attrNames (web.gateway // web.native)
        )) (_: "10.8.0.1");
    in
    {
      enable = true;
      settings = {
        interface = "br0";
        bind-interfaces = true;
        # /etc/hosts NICHT servieren (Diagnose 2026-09-14): NixOS trägt dort
        # 127.0.0.2 <hostname> ein, dnsmasq hätte `mireo` sonst doppelt
        # beantwortet (10.8.0.1 + 127.0.0.2) und `ping mireo` landet auf
        # localhost. Alle statischen Namen kommen aus host-record unten.
        no-hosts = true;
        domain-needed = true;
        bogus-priv = true;
        # Local DNS domain (RFC 8375): <hostname>.intrnl.home.arpa resolves
        # for DHCP leases (automatic), static host-records (FQDN first name
        # below) and short names (expand-hosts). local= keeps the whole
        # zone strictly local — never forwarded upstream. DHCP clients
        # also receive intrnl.home.arpa as search domain automatically.
        # home.arpa stays a local alias zone: service names (Caddy vhosts,
        # wildcard cert, bookmarks) keep their <name>.home.arpa records.
        domain = lanDomain;
        expand-hosts = true;
        local = [
          "/${lanDomain}/"
          "/home.arpa/"
        ];
        # Service aliases (CNAME; target must be known to dnsmasq, so it
        # follows automatically if the target IP ever moves).
        cname = [
          # Startpage alias for the Homepage dashboard (dash VM, .32).
        ];
        # NOTE (dropped 2026-09-16): UCS/AD is gone (libvirt domain ucs5.0
        # retired, no replacement). The AD SRV records lived here; if a new
        # directory ever returns, re-add them scoped to its name.
        dhcp-authoritative = true;
        enable-ra = true;
        dhcp-range = [
          "10.8.0.100,10.8.0.199,255.255.255.0,24h"
          # RA/SLAAC for every prefix on br0 (ULA + FritzBox-PD-GUA, falls
          # die FritzBox je delegiert — landet automatisch, kein Deploy).
          # NOTE: dnsmasq has NO `ra-stateful` flag (it fails with
          # "bad dhcp-range"): a bare `::,constructor:…` range is
          # stateless-only; stateful needs an explicit address range below
          # (dnsmasq then sets the RA managed bit automatically).
          "::,constructor:br0,ra-stateless,64,24h"
          # Stateful DHCPv6 on the static ULA (works independent of PD).
          # (HE routed LAN entfernt 2026-10-10, VPS-unabhängiges v6.)
          "fd00:cafe:1::100,fd00:cafe:1::1ff,64,24h"
        ];
        dhcp-option = [
          "option:router,10.8.0.1"
          # AdGuard (filtering frontend) first, host second: clients get
          # adblock via .30 and keep resolving (unfiltered) if the dns VM
          # is ever down. glibc falls through on timeout/refused.
          "option:dns-server,${vmIps.dns},10.8.0.1"
          # NTP server (chrony VM, hosts/mireo/ntp-microvm.nix, UDP 123).
          "option:ntp-server,${vmIps.ntp}"
          # Same explicitly for DHCPv6 + RA (RDNSS/DNSSL): without this,
          # clients only learn the link-local address via RA default, which
          # some stubs can't use (missing %iface scope). ULA is static.
          "option6:dns-server,[fd00:cafe:1::1]"
          "option6:domain-search,${lanDomain}"
        ];
        # Static IPs via DHCP reservations (not on-guest statics): every
        # homelab service keeps its vm-ips.nix address, but dnsmasq hands it
        # out, so IPs stay centrally managed in one file. Guest MACs are
        # deterministic (02:00:00:10:08:XX from the last octet — same formula
        # as hosts/mireo/microvm-base.nix). Format MAC,IP,name: dnsmasq pins
        # the IP AND serves the DNS name for the lease (short + intrnl.home.arpa
        # FQDN via expand-hosts above; host-record below keeps AAAA/pre-lease A
        # plus the home.arpa service alias).
        # Reservations live outside the dynamic pool (10.8.0.100-.199), so no
        # collisions. (UCS reservation dropped with UCS itself, 2026-09-16.)
        dhcp-host =
          let
            vmIps = import ../../../hosts/mireo/vm-ips.nix;
            # vm-ips IPs must be unique: dnsmasq rejects two dhcp-host
            # entries with the same IP ("duplicate dhcp-host IP address")
            # and the whole daemon dies — taking LAN DNS down with it.
            # Fail at eval time instead of at deploy time.
            uniqueIps = lib.unique (lib.attrValues vmIps) == lib.attrValues vmIps;
            assertUnique =
              if uniqueIps then
                true
              else
                throw "vm-ips.nix: duplicate IP addresses — dnsmasq would refuse to start and take LAN DNS down";
            hex =
              n:
              builtins.elemAt [
                "0"
                "1"
                "2"
                "3"
                "4"
                "5"
                "6"
                "7"
                "8"
                "9"
                "a"
                "b"
                "c"
                "d"
                "e"
                "f"
              ] n;
          in
          assert assertUnique;
          lib.mapAttrsToList (
            name: ip:
            let
              lastOctet = lib.toInt (lib.last (lib.splitString "." ip));
            in
            "02:00:00:10:08:${hex (builtins.div lastOctet 16)}${hex (lib.mod lastOctet 16)},${ip},${name}"
          ) vmIps
          # Freifunk box (real hardware, not a microVM): pins its current .193
          # so monitoring/DNS stay stable. Named ff-bb — its own hostname is
          # "mireo", which collides with ours (seen 2026-10-04 in leases).
          ++ [
            "44:d4:37:8b:d8:69,10.8.0.193,ff-bb"
            # Physical Lexmark MX410de: keep CUPS independent of lease changes.
            "00:21:b7:9d:18:72,10.8.0.198,lexmark"
            # p53 (WLAN): pin the long-standing Grafana scrape target
            # (.176). Without the reservation p53 took dynamic leases
            # (.108 seen 2026-12-28) and the node_exporter target went
            # stale. Ethernet MAC f8:75:a4:7f:0e:dd is not reserved.
            "94:e6:f7:f7:a4:95,10.8.0.176,p53"
            # smolkitten workstation (NFS/SSH pool host): stable address
            # for Grafana/blackbox probes (was a dynamic .122 lease).
            "d0:50:99:95:7b:11,10.8.0.122,smolkitten"
            # Aruba AP515 access point: management IP for probes
            # (was coincidental dynamic .141; lucy.services.ap515).
            "9c:8c:d8:c9:8c:ec,10.8.0.141,ap515"
          ];
        # iVentoy handles ProxyDHCP/TFTP; dnsmasq only assigns leases.
        # Everyone else gets dynamic addresses via DHCPv4/DHCPv6. dnsmasq
        # serves DNS names for its leases automatically, so clients stay
        # reachable as <hostname>.intrnl.home.arpa (plus <hostname>.home.arpa
        # alias for static/service names via host-record below).
        host-record =
          lib.mapAttrsToList (
            name: ip:
            let
              # ULA mirrors the IPv4 last octet, same as microvm-base.nix
              # assigns on the guest (10.8.0.N -> fd00:cafe:1::N).
              lastOctet = lib.last (lib.splitString "." ip);
            in
            "${name}.${lanDomain},${name}.home.arpa,${name},${ip},fd00:cafe:1::${lastOctet}"
          ) staticHosts
          # Freifunk box as ff-bb (v4 only — no known ULA; see dhcp-host).
          ++ [
            "ff-bb.${lanDomain},ff-bb.home.arpa,ff-bb,10.8.0.193"
            # No invented IPv6 address for the physical printer.
            "lexmark.${lanDomain},lexmark.home.arpa,lexmark,10.8.0.198"
            # Reserved physical clients (v4 only, same pattern as above):
            # stable names for Grafana/netwatch regardless of lease state.
            "p53.${lanDomain},p53.home.arpa,p53,10.8.0.176"
            "smolkitten.${lanDomain},smolkitten.home.arpa,smolkitten,10.8.0.122"
            "ap515.${lanDomain},ap515.home.arpa,ap515,10.8.0.141"
          ]
          # Do not override id.helianthus.jetzt: its public TLS certificate
          # lives on the VPS, while mireo only serves that host over HTTP.
          # Status page vanity name (points at the host Caddy redirect
          # vhost below, which routes to /status/homelab on the kuma
          # guest — same pattern as the other webUIs).
          ++ [
            "status.${lanDomain},status.home.arpa,status,10.8.0.1,fd00:cafe:1::1"
            # Cockpit on smolkitten (physical Fedora workstation, .122):
            # the name points at mireo's Caddy vhost below, which proxies
            # to Cockpit's HTTPS :9090 on smolkitten itself.
            "cockpit.smolkitten.${lanDomain},cockpit.smolkitten.home.arpa,cockpit.smolkitten,10.8.0.1,fd00:cafe:1::1"
          ];
        server = [
          "9.9.9.9"
          "1.1.1.1"
          "2620:fe::9"
          "2606:4700:4700::1111"
        ];
      };
    };

  # Boot race: interface=br0 + bind-interfaces, but the unit only ordered
  # itself after network.target — networkd creates br0 asynchronously, so
  # dnsmasq died with "unknown interface br0" (FAILED to start up) on every
  # boot and only recovered via the systemd restart. Pin it to the br0
  # device unit like prometheus-node-exporter below.
  systemd.services.dnsmasq = {
    after = [ "sys-devices-virtual-net-br0.device" ];
    bindsTo = [ "sys-devices-virtual-net-br0.device" ];
  };

  # Pixiecore PXE was replaced by iVentoy (lucy.services.iventoy in
  # services.nix); the disabled pixiecore block was deleted 2026-12-27
  # (see git history) — both claimed UDP 4011+69 and cannot co-run.

  # AdGuard normally maps VM names directly to their guest IPs. Keep the
  # HTTPS service names on Caddy's host in this resolver as well.
  # Host-terminated set (must match the dnsmasq staticHosts overrides
  # above): fxsync, attic, pocket-id, woodpecker, wiki, paperless,
  # openclaw, netwatch, tv, phone, fritz. Missing one here silently breaks LAN HTTPS on the
  # primary (AdGuard) resolver.
  microvm.vms.dns.config.networking.hosts = {
    "10.8.0.198" = [
      "lexmark.intrnl.home.arpa"
      "lexmark.home.arpa"
      "lexmark"
    ];
    "10.8.0.20" = lib.mkForce [ ];
    "fd00:cafe:1::20" = lib.mkForce [ ];
    "10.8.0.31" = lib.mkForce [ ];
    "fd00:cafe:1::31" = lib.mkForce [ ];
    "10.8.0.13" = lib.mkForce [ ];
    "fd00:cafe:1::13" = lib.mkForce [ ];
    "10.8.0.17" = lib.mkForce [ ];
    "fd00:cafe:1::17" = lib.mkForce [ ];
    "10.8.0.36" = lib.mkForce [ ];
    "fd00:cafe:1::36" = lib.mkForce [ ];
    "10.8.0.22" = lib.mkForce [ ];
    "fd00:cafe:1::22" = lib.mkForce [ ];
    "10.8.0.38" = lib.mkForce [ ];
    "fd00:cafe:1::38" = lib.mkForce [ ];
    "10.8.0.1" = [
      "tv.intrnl.home.arpa"
      "tv.home.arpa"
      "tv"
      "phone.intrnl.home.arpa"
      "phone.home.arpa"
      "phone"
      "fritz.intrnl.home.arpa"
      "fritz.home.arpa"
      "fritz"
      "netwatch.intrnl.home.arpa"
      "netwatch.home.arpa"
      "netwatch"
      "fxsync.intrnl.home.arpa"
      "fxsync.home.arpa"
      "fxsync"
      "attic.intrnl.home.arpa"
      "attic.home.arpa"
      "attic"
      "pocket-id.intrnl.home.arpa"
      "pocket-id.home.arpa"
      "pocket-id"
      "woodpecker.intrnl.home.arpa"
      "woodpecker.home.arpa"
      "woodpecker"
      "wiki.intrnl.home.arpa"
      "wiki.home.arpa"
      "wiki"
      "paperless.intrnl.home.arpa"
      "paperless.home.arpa"
      "paperless"
      "openclaw.intrnl.home.arpa"
      "openclaw.home.arpa"
      "openclaw"
      "cockpit.smolkitten.intrnl.home.arpa"
      "cockpit.smolkitten.home.arpa"
      "cockpit.smolkitten"
    ];
    "fd00:cafe:1::1" = [
      "tv.intrnl.home.arpa"
      "tv.home.arpa"
      "tv"
      "phone.intrnl.home.arpa"
      "phone.home.arpa"
      "phone"
      "fritz.intrnl.home.arpa"
      "fritz.home.arpa"
      "fritz"
      "netwatch.intrnl.home.arpa"
      "netwatch.home.arpa"
      "netwatch"
      "fxsync.intrnl.home.arpa"
      "fxsync.home.arpa"
      "fxsync"
      "attic.intrnl.home.arpa"
      "attic.home.arpa"
      "attic"
      "pocket-id.intrnl.home.arpa"
      "pocket-id.home.arpa"
      "pocket-id"
      "woodpecker.intrnl.home.arpa"
      "woodpecker.home.arpa"
      "woodpecker"
      "wiki.intrnl.home.arpa"
      "wiki.home.arpa"
      "wiki"
      "paperless.intrnl.home.arpa"
      "paperless.home.arpa"
      "paperless"
      "openclaw.intrnl.home.arpa"
      "openclaw.home.arpa"
      "openclaw"
      "cockpit.smolkitten.intrnl.home.arpa"
      "cockpit.smolkitten.home.arpa"
      "cockpit.smolkitten"
    ];
  };

  # --- Prometheus router metrics (LAN only) ---
  # Match Prometheus's existing router target; never expose metrics on WAN.
  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = "10.8.0.1";
    enabledCollectors = [ "systemd" ];
  };
  systemd.services.prometheus-node-exporter = {
    after = [ "sys-devices-virtual-net-br0.device" ];
    bindsTo = [ "sys-devices-virtual-net-br0.device" ];
  };

  # --- netwatch: LAN inventory WebUI (loopback, Caddy+ldap-guard front) ---
  # "Welche IPs sind gerade aktiv/erreichbar?" — periodic sweep of the
  # LAN subnet merged with neigh table + dnsmasq leases + this static
  # inventory (script: scripts/netwatch.py, module: netwatch.nix,
  # UI: https://netwatch.home.arpa). Static list = vm-ips guests minus
  # the ntfy alias reservation (.24 is unused; ntfy rides on matrix)
  # plus host + the reservation-only physical devices (ff-bb, lexmark,
  # p53/smolkitten/ap515). Other dynamic clients (phones, …) deliberately
  # stay out — they arrive via leases/neigh/sweep under their real names.
  services.netwatch = {
    enable = true;
    interface = "br0";
    subnets = [ "10.8.0.0/24" ];
    ulaPrefix = "fd00:cafe:1::";
    knownHosts = builtins.removeAttrs (import ../../../hosts/mireo/vm-ips.nix) [ "ntfy" ] // {
      mireo = "10.8.0.1";
      ff-bb = "10.8.0.193";
      lexmark = "10.8.0.198";
      # DHCP-reserved physical clients (see dhcp-host above).
      p53 = "10.8.0.176";
      smolkitten = "10.8.0.122";
      ap515 = "10.8.0.141";
    };
  };

  environment.etc."homelab-portal/index.html".text =
    let
      web = import ../../network/sso-web.nix;
    in
    ''
      <!doctype html>
      <html lang="de"><head><meta charset="utf-8"><title>Homelab – SSO</title></head>
      <body><h1>Homelab</h1><p>Anmeldung über Pocket ID (SSO).</p>
      <ul>
      ${lib.concatMapStringsSep "\n" (host: ''<li><a href="https://${host}/">${host}</a></li>'') (
        lib.attrNames (web.gateway // web.native)
      )}
      </ul></body></html>
    '';

  # --- Caddy: name-based reverse proxy on port 80 for all LAN web UIs ---
  # One entrypoint: http://<name>.home.arpa (DNS from dnsmasq above).
  # The http:// prefix disables Caddy's automatic HTTPS — no public CA
  # issues certs for .home.arpa (RFC 8375). Sync below uses internal TLS
  # and explicit LAN source filtering.
  # Direct ports (CUPS :631 IPP, …) keep working untouched.
  services.caddy =
    let
      vmIps = import ../../../hosts/mireo/vm-ips.nix;
      nixarrIp = vmIps.nixarr;
      aptRepo = pkgs.callPackage ../../../pkgs/lucy-ca/apt-repo.nix { };
      web = import ../../network/sso-web.nix;
      # SSO gateway retired 2026-12-23: former gateway hosts are plain
      # http proxies here now; only native (https) names stay excluded.
      webUIs = lib.filterAttrs (name: _: !(web.native ? "${name}.home.arpa")) {
        grafana = "${vmIps.grafana}:3000";
        prometheus = "${vmIps.grafana}:9090";
        cups = "${vmIps.cups}:631";
        sshkeys = "${vmIps.sshkeys}:80";
        # Jellyfin runs directly on the host (services.jellyfin).
        jellyfin = "127.0.0.1:8096";
        # Hydra CI in der DevOps-VM (woodpecker-IP .17, gleicher Gast).
        hydra = "${(import ../../../hosts/mireo/vm-ips.nix).woodpecker}:3000";
        # LLDAP-UI (Verzeichnis nur fuer smolkitten-POSIX/SSSD).
        lldap = "${(import ../../../hosts/mireo/vm-ips.nix).lldap}:17170";
        # Alias vhost (same target as jellyfin; DNS CNAME above).
        media = "127.0.0.1:8096";
        # Homelab dashboard (Homepage) + startpage alias.
        dash = "${(import ../../../hosts/mireo/vm-ips.nix).dash}:8082";
        start = "${(import ../../../hosts/mireo/vm-ips.nix).dash}:8082";
        # AdGuard Home (filtering + stats UI; DHCP/DNS authoritative: dnsmasq).
        adguard = "${(import ../../../hosts/mireo/vm-ips.nix).dns}:3000";
        # Kuma (own login since gateway retirement; status page stays
        # public via the status.helianthus.jetzt vhost below).
        uptime-kuma = "${(import ../../../hosts/mireo/vm-ips.nix).uptime-kuma}:3001";
        # wiki + paperless are NOT here: their guests trust Remote-*
        # identity headers with local login disabled, so they must sit
        # behind the ldap-guard vhosts below (explicit https + 308).
        vpn = "unix//run/lan-vpn.sock";
        iventoy = "127.0.0.1:26000";
        ntfy = "${(import ../../../hosts/mireo/vm-ips.nix).matrix}:80";
        # nixarr VM: one host per app, all on the same guest address.
        prowlarr = "${nixarrIp}:9696";
        sonarr = "${nixarrIp}:8989";
        radarr = "${nixarrIp}:7878";
        bazarr = "${nixarrIp}:6767";
        qbittorrent = "${nixarrIp}:5252";
      };
      # Former SSO-gateway hosts, now plain https proxies (no auth in
      # front — each app has its own login; TLS kept so existing
      # https:// bookmarks and dashboard tiles keep working).
      formerGatewayHttps = {
        prowlarr = "${nixarrIp}:9696";
        sonarr = "${nixarrIp}:8989";
        radarr = "${nixarrIp}:7878";
        bazarr = "${nixarrIp}:6767";
        qbittorrent = "${nixarrIp}:5252";
        prometheus = "${vmIps.grafana}:9090";
        adguard = "${(import ../../../hosts/mireo/vm-ips.nix).dns}:3000";
        dash = "${(import ../../../hosts/mireo/vm-ips.nix).dash}:8082";
        start = "${(import ../../../hosts/mireo/vm-ips.nix).dash}:8082";
        vpn = "unix//run/lan-vpn.sock";
        iventoy = "127.0.0.1:26000";
        uptime-kuma = "${(import ../../../hosts/mireo/vm-ips.nix).uptime-kuma}:3001";
        jellyfin = "127.0.0.1:8096";
        media = "127.0.0.1:8096";
        hydra = "${(import ../../../hosts/mireo/vm-ips.nix).woodpecker}:3000";
      };
      # Vanity URL for the declarative status page (302 to the real path so
      # the page's relative /api calls keep working — a rewrite would break
      # them). DNS: status.home.arpa host-record above.
      statusRedir = {
        "http://status.home.arpa" = "redir http://uptime-kuma.home.arpa/status/homelab 302";
      };
      # Optional custom NixOS Xfce payload, not used by default netboot.xyz.
      # Statische
      # Dateien aus /data/pxe unter http://10.8.0.1/boot/* (IP-Literal, damit
      # iPXE kein DNS braucht). Alle anderen Pfade auf der IP bleiben 404
      # wie ohne diesen VHost (Caddy-Default für unbekannte Sites).
      pxeBoot = {
        "http://10.8.0.1" = ''
          handle /boot/* {
            uri strip_prefix /boot
            root * /data/pxe
            file_server
          }
        '';
      };
    in
    {
      enable = true;
      # Every HTTPS site declares its cert explicitly (wildcard or ACME on
      # the VPS). Auto-HTTPS would redirect plain-HTTP proxy targets like
      # http://helianthus.jetzt (TLS terminates on the VPS) into a loop.
      globalConfig = ''
        auto_https off
      '';
      virtualHosts =
        lib.mapAttrs' (
          name: target:
          lib.nameValuePair "http://${name}.home.arpa" {
            extraConfig = "reverse_proxy ${target}";
          }
        ) webUIs
        // lib.mapAttrs' (name: cfg: lib.nameValuePair name { extraConfig = cfg; }) statusRedir
        // lib.mapAttrs' (name: cfg: lib.nameValuePair name { extraConfig = cfg; }) pxeBoot
        // lib.mapAttrs' (
          host: hc:
          lib.nameValuePair "https://${host}" {
            extraConfig = ''
              tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
              reverse_proxy ${hc.upstream} {
                header_up Host ${host}
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            '';
          }
        ) web.native
        // lib.mapAttrs' (
          host: target:
          lib.nameValuePair "https://${host}.home.arpa" {
            extraConfig = ''
              tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
              reverse_proxy ${target}
            '';
          }
        ) formerGatewayHttps
        // lib.mapAttrs' (
          host: _:
          lib.nameValuePair "http://${host}" {
            extraConfig = "redir https://${host}{uri} 308";
          }
        ) web.native
        // {
          # Minimal apt repo for Ubuntu/Debian clients: the public CA .deb.
          # Deliberately not behind SSO — clients need it before they can
          # trust any TLS endpoint. Wildcard TLS authenticates mireo.
          "https://apt.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            root * ${aptRepo}
            file_server
          '';
          # Cockpit on smolkitten (Fedora workstation, .122:9090 HTTPS
          # with a self-signed cert): plain-HTTP LAN vhost like webUIs —
          # the wildcard cert (*.home.arpa) does not cover this two-label
          # name. Upstream TLS verification is skipped (self-signed);
          # the Host header must be the public name or Cockpit's
          # websocket Origin check fails. Login is the SSSD/LDAP user
          # (lucy, sudo via /etc/sudoers.d/lucy on smolkitten).
          "http://cockpit.smolkitten.home.arpa".extraConfig = ''
            reverse_proxy https://10.8.0.122:9090 {
              header_up Host cockpit.smolkitten.home.arpa
              transport http {
                tls_insecure_skip_verify
              }
            }
          '';
          # Woodpecker CI (devops guest :8000): LAN plain HTTP for browsing.
          # Logins + GitHub webhooks use the public name below (there is a
          # single WOODPECKER_HOST), so LAN logins redirect to it.
          "http://woodpecker.home.arpa".extraConfig = ''
            reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).woodpecker}:8000
          '';
          # gelbetasse VPS terminates TLS and proxies here over Tailscale
          # preserving Host (same pattern as nix2twink.gay below).
          "http://ci.gelbetasse.org".extraConfig = ''
            reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).woodpecker}:8000 {
              header_up X-Forwarded-Proto https
              header_up X-Forwarded-Host ci.gelbetasse.org
            }
          '';
          # Vaultwarden (vaultwarden guest :8222, migrated from the
          # gelbetasse Docker container 2026-12-28): gelbetasse VPS
          # terminates TLS and proxies here over Tailscale preserving
          # Host (hosts/gelbetasse/vault.caddy). The guest firewall
          # permits 8222 only from mireo (.1) — this vhost is the sole
          # caller. No LAN vhost: DOMAIN is the public URL, clients
          # always use vault.gelbetasse.org.
          "http://vault.gelbetasse.org".extraConfig = ''
            reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).vaultwarden}:8222 {
              header_up X-Forwarded-Proto https
              header_up X-Forwarded-Host vault.gelbetasse.org
            }
          '';
          # ap515-webui public demo: backend lucy.services.ap515webui
          # (mock mode, loopback :8915 on mireo -- no AP contact, no
          # secrets). gelbetasse VPS terminates TLS and proxies over
          # Tailscale preserving Host (hosts/gelbetasse/ap515.caddy),
          # same pattern as vault above.
          "http://ap515.gelbetasse.org".extraConfig = ''
            reverse_proxy 127.0.0.1:8915 {
              header_up X-Forwarded-Proto https
              header_up X-Forwarded-Host ap515.gelbetasse.org
            }
          '';
          # musicbox WebUI: optional LDAP login (ldap-guard on
          # 127.0.0.1:9099). LAN guests may queue only; a valid Basic
          # login (triggered via /ldap-login; legacy /sso/ redirects
          # there) unlocks full control via Remote-User, off-LAN a
          # login is mandatory. Browser-supplied identity headers are
          # stripped; the backend only trusts Remote-User from mireo.
          "http://music.home.arpa".extraConfig = "redir https://music.home.arpa{uri} 308";
          "https://music.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -Remote-Groups
              request_header -Remote-Email
              request_header -Remote-Name
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              request_header -X-Auth-Request-Email
              request_header -X-Auth-Request-Preferred-Username
              request_header -X-Auth-Request-Groups
              handle /ldap-login {
                # route{} pins the order: plain handle{} would run
                # `redir` before `forward_auth` (directive sorting).
                route {
                  forward_auth 127.0.0.1:9099 {
                    uri /auth
                    copy_headers Remote-User
                  }
                  # Back to the Live UI when the login link was clicked
                  # there; the Standard UI (/) has no EQ and a hard
                  # redirect home reads like a failed login. The
                  # ?next=/live query is the reliable signal (musicbox
                  # pages send Referrer-Policy: no-referrer, so browsers
                  # suppress Referer); the header matcher is a fallback.
                  @tolive query next=/live
                  redir @tolive /live 302
                  @fromlive header Referer *music.home.arpa/live*
                  redir @fromlive /live 302
                  redir * / 302
                }
              }
              handle /sso/* {
                redir * /ldap-login 302
              }
              @local remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64
              handle @local {
                @hasauth header Authorization "Basic *"
                reverse_proxy @hasauth 127.0.0.1:9099 {
                  method GET
                  rewrite /auth
                  @authenticated status 2xx
                  handle_response @authenticated {
                    request_header Remote-User {rp.header.Remote-User}
                  }
                  handle_response {
                    request_header -Remote-User
                  }
                }
                reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).musicbox}:8095 {
                  header_up -Authorization
                }
              }
              handle {
                forward_auth 127.0.0.1:9099 {
                  uri /auth
                  copy_headers Remote-User
                }
                reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).musicbox}:8095 {
                  header_up -Authorization
                }
              }
            }
          '';
          # nanobot WebUI: LDAP login (ldap-guard on 127.0.0.1:9099)
          # in front via forward_auth, then the app's own token after.
          "http://nanobot.home.arpa".extraConfig = "redir https://nanobot.home.arpa{uri} 308";
          "https://nanobot.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User
              }
              reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).nanobot}:8765 {
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            }
          '';
          # netwatch LAN inventory: LDAP login (ldap-guard) in front —
          # a live network map (every device + MAC) is not plain-LAN
          # material like Grafana's http vhost. App itself is loopback
          # only (127.0.0.1:8911, services.netwatch above).
          "http://netwatch.home.arpa".extraConfig = "redir https://netwatch.home.arpa{uri} 308";
          "https://netwatch.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User
              }
              reverse_proxy 127.0.0.1:8911 {
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            }
          '';
          # Tvheadend Kabel-TV: LDAP login (ldap-guard) in front —
          # Tvheadend itself has no LDAP, so the backend runs --noacl
          # on loopback only (127.0.0.1:9981, lucy.services.tvheadend) and
          # the browser must authenticate as an LLDAP user here first.
          # HLS/M3U playback rides the same vhost.
          "http://tv.home.arpa".extraConfig = "redir https://tv.home.arpa{uri} 308";
          "https://tv.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User
              }
              reverse_proxy 127.0.0.1:9981 {
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            }
          '';
          # FRITZ!Box UI: LDAP login (ldap-guard) in front — the box
          # itself only knows local users (no LDAP bind for its WebUI;
          # verified against the 8.02 export schema), so the guard is
          # the homelab-LAN front door and the box login is stage two.
          # Upstream needs an explicit Host (verified live: foreign
          # Host header -> 400 from the box). Direct br0->box UI
          # traffic is dropped in the fritz-ui-deny tables above.
          "http://fritz.home.arpa".extraConfig = "redir https://fritz.home.arpa{uri} 308";
          "https://fritz.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User
              }
              reverse_proxy 192.168.178.1 {
                header_up Host 192.168.178.1
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            }
          '';
          # Telefonanlage (PBX WebUI + WebSIP): LDAP login (ldap-guard,
          # same pattern as tv/netwatch) in front of the loopback app
          # (127.0.0.1:8912, services.phoneWebui). Exception: /ws is
          # Asterisk's SIP-over-WebSocket upgrade for the browser
          # softphone — proxied straight to Asterisk's loopback HTTP
          # server (127.0.0.1:8088) WITHOUT ldap-guard, because the SIP
          # REGISTER digest auth is the credential there (a Basic-auth
          # prompt would break JsSIP and make no sense for a socket).
          "http://phone.home.arpa".extraConfig = "redir https://phone.home.arpa{uri} 308";
          "https://phone.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -Remote-Groups
              request_header -Remote-Email
              request_header -Remote-Name
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              @ws path /ws
              handle @ws {
                reverse_proxy 127.0.0.1:8088
              }
              handle {
                forward_auth 127.0.0.1:9099 {
                  uri /auth
                  copy_headers Remote-User
                }
                reverse_proxy 127.0.0.1:8912 {
                  header_up -Remote-User
                  header_up -X-Forwarded-User
                  header_up -X-Auth-Request-User
                }
              }
            }
          '';
          # OpenClaw gateway: TLS reverse proxy + LDAP guard in front
          # (nanobot pattern; the app's own token auth still applies
          # after). Direct :18789 on the guest stays reachable on the
          # bridge — this vhost is the guarded front door.
          "http://openclaw.home.arpa".extraConfig = "redir https://openclaw.home.arpa{uri} 308";
          "https://openclaw.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User
              }
              reverse_proxy ${vmIps.openclaw}:18789 {
                header_up -Remote-User
                header_up -X-Forwarded-User
                header_up -X-Auth-Request-User
              }
            }
          '';
          # wiki (Dokuwiki authgateway) + paperless trust Remote-*
          # headers with local login disabled — without a guard any LAN
          # client could spoof Remote-User/Groups (wiki superuser!).
          # Strip client-supplied identity headers, then let
          # ldap-guard mint them after a real LDAP bind (nanobot
          # pattern, plus Remote-Groups for wiki's @admins).
          "http://wiki.home.arpa".extraConfig = "redir https://wiki.home.arpa{uri} 308";
          "https://wiki.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -Remote-Groups
              request_header -Remote-Email
              request_header -Remote-Name
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              request_header -X-Auth-Request-Groups
              forward_auth 127.0.0.1:9099 {
                uri /auth
                copy_headers Remote-User Remote-Groups
              }
              reverse_proxy ${vmIps.wiki}:8080
            }
          '';
          "http://paperless.home.arpa".extraConfig = "redir https://paperless.home.arpa{uri} 308";
          "https://paperless.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            route {
              request_header -Remote-User
              request_header -Remote-Groups
              request_header -Remote-Email
              request_header -Remote-Name
              request_header -X-Forwarded-User
              request_header -X-Auth-Request-User
              request_header -X-Auth-Request-Groups
              # API-token clients keep working without a browser login;
              # the token is verified by paperless itself.
              @apitoken header Authorization "Token *"
              handle @apitoken {
                reverse_proxy ${vmIps.paperless}:28981
              }
              handle {
                forward_auth 127.0.0.1:9099 {
                  uri /auth
                  copy_headers Remote-User
                }
                reverse_proxy ${vmIps.paperless}:28981
              }
            }
          '';
          "http://attic.home.arpa".extraConfig = "redir https://attic.home.arpa{uri} 308";
          "https://attic.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            @lan remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64 100.64.0.0/10
            handle @lan {
              reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).attic}:80
            }
            handle {
              respond 403
            }
          '';
          # gelbetasse terminates TLS and preserves Host over Tailscale.
          # Only Matrix client/federation paths are public, never Synapse admin.
          "http://nix2twink.gay".extraConfig = ''
            handle /.well-known/matrix/server {
              header Content-Type application/json
              respond `{"m.server":"nix2twink.gay:443"}` 200
            }
            handle /.well-known/matrix/client {
              header Content-Type application/json
              header Access-Control-Allow-Origin "*"
              respond `{"m.homeserver":{"base_url":"https://nix2twink.gay"},"org.matrix.msc4143.rtc_foci":[{"type":"livekit","livekit_service_url":"https://rtc.nix2twink.gay/livekit/jwt"}]}` 200
            }
            @matrix path /_matrix/* /_synapse/client/*
            handle @matrix {
              reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).matrix}:8008 {
                trusted_proxies 100.112.227.34/32
                header_up X-Forwarded-Proto https
                header_up X-Forwarded-Host nix2twink.gay
              }
            }
            handle / {
              redir https://chat.nix2twink.gay/ 302
            }
            handle {
              respond "Not Found" 404
            }
          '';
          # Keep Element on a separate origin from Matrix media/API responses.
          "http://chat.nix2twink.gay".extraConfig = ''
            root * ${elementWeb}
            encode zstd gzip
            header {
              X-Content-Type-Options nosniff
              X-Frame-Options SAMEORIGIN
              Referrer-Policy strict-origin-when-cross-origin
            }
            header /config*.json Cache-Control "no-store"
            file_server
          '';
          # Cuddles (Mastodon Glitch Edition): the public VPS terminates TLS
          # and proxies here over Tailscale on plain HTTP. Keep the Host
          # header; static media comes from disk and streaming from the
          # Mastodon unix socket. Everything else goes to Puma on :3000.
          "http://cuddles.jetzt".extraConfig = ''
            handle /system/* {
              uri strip_prefix /system
              root * /var/lib/mastodon/public-system
              file_server
            }
            handle /api/v1/streaming* {
              reverse_proxy unix//run/mastodon-streaming/streaming-1.socket
            }
            handle {
              reverse_proxy 127.0.0.1:3000 {
                header_up X-Forwarded-Proto https
                header_up X-Forwarded-Host cuddles.jetzt
                header_up X-Real-IP {remote_host}
              }
            }
          '';
          # Pocket ID public issuer (OIDC discovery/JWKS for native clients
          # such as Mastodon/Grafana); the VPS terminates TLS and proxies
          # here over plain HTTP, mireo forwards to the pocket-id guest.
          "http://id.helianthus.jetzt".extraConfig = ''
            reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).pocket-id}:1411 {
              header_up X-Forwarded-Proto https
              header_up X-Forwarded-Host id.helianthus.jetzt
              header_up Host id.helianthus.jetzt
            }
          '';
          # The central login portal owns the public root now.
          "http://helianthus.jetzt".extraConfig = ''
            root * /etc/homelab-portal
            file_server
          '';
          # Public read-only status page; never expose Kuma's unauthenticated
          # admin UI or Socket.IO API (local auth is disabled behind SSO).
          # TLS terminates on gelbetasse; keep all page/API requests on this
          # public origin instead of redirecting visitors to *.home.arpa.
          "http://status.helianthus.jetzt".extraConfig =
            let
              slug = config.services.uptime-kuma-sync.statusPage.slug;
            in
            ''
              handle / {
                redir * /status/${slug} 302
              }
              @status {
                method GET HEAD
                path /status/${slug} /status/${slug}/* /api/status-page/${slug} /api/status-page/${slug}/* /api/status-page/heartbeat/${slug} /assets/* /icon.svg
              }
              handle @status {
                reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).uptime-kuma}:3001 {
                  header_up X-Forwarded-Proto https
                  header_up X-Forwarded-Host status.helianthus.jetzt
                }
              }
              handle {
                respond "Not Found" 404
              }
            '';
          "http://pocket-id.home.arpa".extraConfig = "redir https://pocket-id.home.arpa{uri} 308";
          "https://pocket-id.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).pocket-id}:1411
          '';
          # Compatibility URLs now offer only the SSO entry points.
          "https://sso.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            root * /etc/homelab-portal
            file_server
          '';
          "https://auth.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            redir https://sso.home.arpa/ 302
          '';
          "https://fxsync.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            # Check the socket peer, never a caller-supplied forwarded address.
            @lan remote_ip 127.0.0.1 ::1 10.8.0.0/24 fd00:cafe:1::/64
            handle @lan {
              reverse_proxy ${(import ../../../hosts/mireo/vm-ips.nix).fxsync}:5000
            }
            handle {
              respond 403
            }
          '';
          # Catch-all: every other *.home.arpa name pointing at mireo gets the
          # same wildcard cert instead of a per-host internal CA leaf.
          "https://*.home.arpa".extraConfig = ''
            tls ${certs.wildcardCertPath} ${certs.wildcardKeyPath}
            respond 404
          '';
        };
    };

  # TEMP 2026-11-28: the 7 TB SAS disk holding /data is offline (state=offline,
  # /dev/sda1 unopenable). The mount makes switch-to-configuration fail the
  # whole deploy, so it is removed here and in hosts/mireo/optional-data.nix
  # until the disk is back. Consumers stay guarded by ConditionPathIsMountPoint
  # and simply skip meanwhile. Re-add both blocks when the disk is restored.
  # mireo must not fall back to the smolkitten merrick-g pool for /data
  # either (removed 2026-12-25): boot/deploy stay independent of smolkitten.

  systemd.tmpfiles.rules = [
    # /data rules apply only via mireo-data-setup once a real /data mount
    # exists (boot tmpfiles excludes /data) — create dirs only, never
    # chown/recurse: a squash-backed mount EPERMs on chown (Z exited 73).
    "d /data 0755 - - - -"
    # PXE-Netboot-Ablage (aus `nix build .#pxe-desktop-boot`: bzImage/initrd,
    # grub.pxe/grubx64.efi/boot-grub-cfg/*.ipxe, per scp hierher syncen;
    # Caddy serviert /boot/*; unabhaengig vom iVentoy-Start).
    "d /data/pxe 0755 - - - -"
    # Jellyfin library (host service; was the microVM virtiofs share source).
    "d /data/Jellyfin 0755 - - - -"
  ];

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    # mDNS stays LAN-only: never advertise/respond via the WAN.
    settings = {
      server.allow-interfaces = [
        "br0"
        "lo"
      ];
      publish = {
        disable-publishing = false;
        disable-user-service-publishing = false;
        publish-addresses = true;
      };
    };
    extraServiceFiles.nfs = ''
      <?xml version="1.0" standalone='no'?>
      <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
      <service-group>
        <name replace-wildcards="yes">%h data</name>
        <service>
          <type>_nfs._tcp</type>
          <port>2049</port>
          <txt-record>path=/data</txt-record>
        </service>
      </service-group>
    '';
  };

  # --- NFS export /data ---
  # The export is rw-as-lucy for trusted LAN ranges only (the former
  # untrusted Windows gaming guest at .40 was dropped 2026-12-23).
  services.nfs.server = {
    enable = true;
    exports = ''
      /data 10.8.0.0/28(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.16/28(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.32/29(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.42/31(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.44/30(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.48/28(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.64/26(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint) 10.8.0.128/25(rw,sync,no_subtree_check,all_squash,anonuid=1000,anongid=100,insecure,mountpoint)
    '';
  };

  # --- Tailscale network unit (mark as unmanaged) ---
  systemd.network.networks."50-tailscale" = {
    matchConfig.Name = "tailscale0";
    linkConfig = {
      ActivationPolicy = "manual";
      Unmanaged = true;
    };
  };

  boot.loader.systemd-boot.enable = true;

  lucy.topology = {
    deviceType = "router";
    icon = "devices.router";
    hardware.info = "Mini-PC · 4-port NIC";
  };
}
