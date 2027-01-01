{ pkgs, ... }: {
  # --- Voice stack (Asterisk PJSIP + services.voip + phone WebUI) ---
  # Enabled 2026-12-31: the full PBX (SIP phones + Eventphone trunks +
  # fax in/out + browser WebSIP via https://phone.home.arpa). First
  # deploy builds Asterisk+spandsp from source once (cached afterwards);
  # `systemctl restart asterisk` once after the package swap so the fax
  # modules load. Secrets: only sops KEY NAMES are referenced here;
  # passwords live encrypted in hosts/mireo/secrets.yaml and decrypted in
  # /run/secrets (tmpfs, never in the Nix store). See the secrets page in hosts/mireo/wiki-pages/.
  # No firewall changes: br0 is trusted, SIP/RTP are outbound-initiated.
  # Fax spools live on the rootfs (/var/lib/asterisk/fax): /data is
  # offline (hosts/mireo/optional-data.nix excludes its tmpfiles), so
  # /data/fax would never be created and ReceiveFAX would fail.
  services.asteriskLocal = {
    enable = true;
    secrets.enable = true; # sops-template rendering (passwords stay out of the store)

    # Local SIP phones (softphones/IP phones register here, then dial
    # 999 = local test, 0310 = EPVPN announcement via trunk, 100 = hello-world).
    # Passwords live in hosts/mireo/secrets.yaml (asterisk.phones.<name>).
    openFirewall = false; # NOTE: Easybell RTP range mismatch (20000-50000 vs module 10000-20000), see NETWORKING TODO in modules/nixos/voip.nix
    phones.lucy = {
      extension = "1001";
      passwordSecret = "asterisk/phones/lucy";
      # Browser softphone (WebSIP tab in the phone WebUI) plus any
      # WebRTC-capable client on this account.
      webRtc = true;
    };
    extraExtensions = "";
    # Fax: res_fax package + T.38 + [fax-in] + poller. Inbound fax route
    # is the 2nd EPVPN extension (6983, see eventphone-fax client below).
    # The Easybell DID is voice (inboundExtension=lucy); outbound fax
    # goes via the easybell-main trunk below. A separate Easybell fax
    # DID (faxDids + easybell-fax client) can be added later without
    # touching the dialplan shape.
    # NOTE: package swap + dialplan need `systemctl restart asterisk` once.
    fax = {
      enable = true;
      inboxDir = "/var/lib/asterisk/fax/inbox";
    };
    faxSend = {
      enable = true;
      outboxDir = "/var/lib/asterisk/fax/outbox";
      queuedDir = "/var/lib/asterisk/fax/queued";
      # Easybell trunk (PSTN outbound fax). Same DID as voice for now
      # (single portal line); switch trunk+callerId to an easybell-fax
      # client when a separate fax DID exists.
      trunk = "easybell-main";
      registrar = "voip.easybell.de";
      callerId = "490000000000"; # own Easybell number (voice DID) — REDACTED in public repo, real value only in local checkout/sops override
    };
  };

  # Password rotation: update sops, then
  #   systemctl restart voip-render-trunks && asterisk -rx 'core reload'
  services.voip = {
    enable = true;
    localTest.enable = true; # dial 999 from any internal phone
    # Easybell SIP-Trunk/VoIP (portal 2026-12-31): username = number
    # itself (00-prefix), registrar voip.easybell.de. Password in
    # sops voip/easybell-main (verified against portal value).
    # Number values REDACTED in this public repo (placeholder digits) —
    # restore the real Easybell number from the local checkout/sops
    # override before deploying the trunk from this tree.
    clients.easybell-main = {
      provider = "easybell";
      username = "00490000000000";
      passwordFile = "/run/secrets/voip/easybell-main";
      did = "00490000000000"; # Stammnummer E.164 without '+'
      contactUser = "490000000000"; # Hauptnummer ohne 00; falls inbound routing fails, use the portal "Zentrale" form (...000 suffix)
      inboundExtension = "lucy"; # PJSIP endpoint (ext 1001)
      # Outbound PSTN from internal phones. Patterns require >=9
      # digits (national) so short EPVPN specials (0310, 09xx) keep
      # matching the eventphone trunk (pattern specificity + length).
      localPatterns = [
        "_00."
        "_0[1-9]XXXXXX."
      ];
    };
    # Eventphone (per-event account from Guru3; transport UDP).
    # NOTE: event SIP has no dial-out — inbound + internal only.
    clients.eventphone = {
      provider = "eventphone";
      username = "4309"; # Guru3 extension/SIP username
      passwordFile = "/run/secrets/voip/eventphone";
      did = "4309"; # Guru3 extension number (client_uri + inbound match)
      inboundExtension = "lucy"; # phone account name (PJSIP endpoint), NOT a dialplan ext!
      # EPVPN dialplan: 0-prefix specials (0310, 09…, 01999…) + 2100-7999
      # user range + emergency. Local numbers must avoid these (999/100/
      # phones do — no 0XXX/2XXX-7XXX locals, see module docs).
      localPatterns = [
        "_0X."
        "_[2-7]XXX"
        "110"
        "112"
      ];
    };
    # Fax-only client (2nd EPVPN extension, no phone target): inbound to
    # its own number loops back into [fax-in]. Hairpin test: poller sends
    # to 6983, EPVPN routes back, ReceiveFAX lands in /data/fax/inbox.
    clients.eventphone-fax = {
      provider = "eventphone";
      username = "6983"; # 2nd Guru3 extension (fax number)
      passwordFile = "/run/secrets/voip/eventphone-fax";
      did = "6983";
      inboundExtension = null; # fax-only (see faxDids)
      faxDids = [ "6983" ];
    };
  };
  sops.secrets."voip/easybell-main" = { };
  sops.secrets."voip/eventphone" = { };
  sops.secrets."voip/eventphone-fax" = { };

  # --- Phone WebUI + WebSIP (modules/nixos/phone-webui.nix) ---
  # Loopback :8912 behind Caddy + ldap-guard at https://phone.home.arpa
  # (settings.nix; /ws goes straight to Asterisk, SIP-auth protected).
  # Fax spool dirs follow asteriskLocal.fax/faxSend above by default.
  services.phoneWebui.enable = true;

  # --- Minecraft server (Paper + Geyser, manual ~/mcserver dir) ---
  # Only the SERVICE is declarative (modules/nixos/minecraft.nix): the unit
  # runs `java -jar server.jar nogui` as lucy in /home/lucy/mcserver, world,
  # plugins and configs stay manual files. Reachable on the trusted LAN
  # without opening WAN ports. lucy manages the unit without root
  # (polkit): systemctl start/stop/restart/status minecraft.
  lucy.services.minecraft = {
    enable = true;
    # Stop Paper when empty (frees ~2-4G RAM), wake on first join via the
    # proxy. Prerequisite in ~/mcserver/server.properties (manual file):
    # rcon.enabled=true + rcon.port + a password. Verified 2026-12-16:
    # properties are correct, but RCON was enabled after the running
    # server started, so the watcher saw "connection refused" until the
    # next restart (done by stopping the server; the proxy restarts it
    # on first join and the watcher then works). -Xms=-Xmx=4G with
    # AlwaysPreTouch keeps the full heap resident while running.
    idleStop = true;
    # Tailnet players connect to the mireo Tailscale IP on :25565.
    tailscale = true;
    # Public players connect to gelbetasse.org:25565; an SSH reverse tunnel
    # from mireo carries that port to the local server. Requires SSH key auth
    # as root there, `GatewayPorts clientspecified` in the VPS sshd, and the
    # VPS provider's firewall/security group to allow TCP 25565.
    tailscaleForwardHost = "gelbetasse.org";
  };

  # --- Mumble voice server (NixOS murmur, TCP+UDP 64738) ---
  # `password` bleibt leer und clientCertRequired ist false: jeder im LAN
  # (br0 trusted), im Tailnet oder über den Public-Tunnel darf ohne Passwort
  # joinen. Kein WAN-Port auf mireo: openFirewall=false, nur tailscale0 unten
  # explizit öffnen. Clients: mumble://mireo.home.arpa (LAN),
  # mumble://<tailnet-ip> (Tailscale), mumble://gelbetasse.org (TCP-Tunnel).
  services.murmur = {
    enable = true;
    openFirewall = false;
    registerName = "Mireo";
    welcometext = "Willkommen auf dem Mireo Mumble-Server - jeder ist willkommen.";
  };
  # Jitsi videobridge media (UDP 10000) additionally on the tailnet.
  networking.firewall.interfaces."tailscale0".allowedUDPPorts = [
    64738
    10000
  ];

  # Public ohne Tailscale: SSH-Reverse-Tunnel gelbetasse.org:64738/TCP ->
  # 127.0.0.1:64738 auf mireo (gleicher Mechanismus wie Minecraft :25565).
  # OpenSSH beherrscht kein UDP-Forwarding: Voice läuft über TCP (leicht
  # erhöhte Latenz, Mumble-Clients zeigen "UDP nicht verfügbar" — Connection
  # funktioniert trotzdem, notfalls "Force TCP" in den Client-Einstellungen).
  # VPS-Voraussetzungen: GatewayPorts clientspecified (bereits für Minecraft),
  # TCP 64738 im Provider-Firewall freigeben, lucys SSH-Key in root@gelbetasse
  # authorized_keys + Host-Key in ~lucy/.ssh/known_hosts.
  systemd.services."mumble-gelbetasse-forward" = {
    description = "Forward gelbetasse.org:64738/TCP to local Mumble";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "murmur.service"
    ];
    wants = [
      "network-online.target"
      "murmur.service"
    ];
    serviceConfig = {
      Type = "simple";
      User = "lucy";
      # Leere Bind-Adresse = Wildcard (GatewayPorts clientspecified).
      # Explizites 0.0.0.0 wird von OpenSSH 10 hier als Loopback behandelt.
      ExecStart = "${pkgs.openssh}/bin/ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes -R ':64738:127.0.0.1:64738' root@gelbetasse.org";
      Restart = "always";
      RestartSec = "10s";
    };
  };

  # --- Tor middle relay (public via gelbetasse, modules/nixos/tor-relay.nix) ---
  # Tor binds loopback on mireo only; the SSH reverse tunnel
  # (tor-gelbetasse-forward, same pattern as mumble above) exposes
  # gelbetasse.org:9001 (ORPort) and :9030 (DirPort), and the descriptor
  # advertises gelbetasse.org — mireo's WAN stays closed (no FritzBox
  # port forward). Middle relay, not exit: ExitPolicy is reject *:*.
  # VPS prerequisites beyond the existing tunnel setup: provider
  # firewall must allow TCP 9001+9030 inbound on gelbetasse.
  lucy.services.torRelay = {
    enable = true;
    nickname = "mireo";
    contactInfo = "mireo tor relay via gelbetasse.org";
    orPort = 9001;
    dirPort = 9030;
    publicAddress = "gelbetasse.org";
    forwardHost = "gelbetasse.org";
    bandwidthRate = "5 MB";
    bandwidthBurst = "10 MB";
  };

  # --- Jitsi Meet (public: https://radmobil.casa) ---
  # Kompletter NixOS-Stack: Prosody + Jicofo + Videobridge + Web-Assets.
  # hostName MUSS der öffentliche DNS-Name sein (radmobil.casa zeigt auf den
  # gelbetasse.org-VPS). Der VPS terminiert TLS und proxyt über Tailscale auf
  # mireo:80 — gleiches Muster wie cuddles.jetzt / helianthus.jetzt. Caddy auf
  # mireo serviert die Web-App therefore plain HTTP (auto_https ist aus).
  services.jitsi-meet = {
    enable = true;
    hostName = "radmobil.casa";
    nginx.enable = false; # Caddy auf mireo besitzt :80
    caddy.enable = true;
    prosody.lockdown = true; # Jitsi-only XMPP: kein Federation, kein File-Proxy
    config = {
      enableWelcomePage = false;
      # Direkt ins Meeting, Mikrofon an: kein "gemuted" durch Prejoin-Screen
      # oder serverseitige Start-Mute-Defaults.
      prejoinPageEnabled = false;
      startWithAudioMuted = false;
      # Zwei Clients sollen nicht P2P über externen STUN versuchen, sondern
      # immer über den JVB (der Public-Pfad läuft über den VPS-DNAT).
      p2p.enabled = false;
      defaultLang = "de";
      # Kein Jibri auf mireo: UI-Buttons für Aufnahme/Streaming ausblenden.
      fileRecordingsEnabled = false;
      liveStreamingEnabled = false;
    };
    interfaceConfig = {
      SHOW_JITSI_WATERMARK = false;
      SHOW_WATERMARK_FOR_GUESTS = false;
    };
  };
  # Jitsi discovers TURN through XMPP extdisco, not config.externalServices.
  # coturn on the VPS is no-auth and restricted to the JVB peer. WebRTC still
  # requires a username and credential in the RTCIceServer, so use placeholders.
  services.prosody.virtualHosts."radmobil.casa".extraConfig = ''
    local no_auth_placeholder = "unused"
    external_services = {
      { type = "turn", host = "radmobil.casa", port = 443, transport = "tcp", username = no_auth_placeholder, password = no_auth_placeholder };
    }
  '';
  # Das Jitsi-Modul erzeugt den VHost ohne Scheme -> Caddy behandelt ihn als
  # HTTPS (:443). Der VPS proxyt aber auf :80, daher die Site-Adresse explizit
  # auf http:// setzen (extraConfig des Moduls bleibt erhalten).
  services.caddy.virtualHosts."radmobil.casa".hostName = "http://radmobil.casa";
  # Media: UDP 10000. Der VPS DNATet UDP 10000 auf diese Tailnet-Adresse;
  # publicAddress ist die radmobil.casa-A (VPS), damit Remote-Clients den
  # Public-Endpunkt als ICE-Kandidaten bekommen (iptables-Regel auf dem VPS,
  # siehe die Wiki-Seiten in hosts/mireo/wiki-pages/).
  services.jitsi-videobridge = {
    openFirewall = false; # br0 trusted, tailnet see above, WAN via VPS DNAT
    nat.localAddress = "100.97.199.70"; # mireo Tailscale-IP
    nat.publicAddress = "77.68.49.160"; # gelbetasse.org / radmobil.casa A
  };
  # nixpkgs markiert die gepackte Jitsi-Web-App wegen gebündeltem libolm als
  # insecure. Version hier explizit erlauben; bei flake-update prüfen.
  nixpkgs.config.permittedInsecurePackages = [
    "jitsi-meet-1.0.9365"
    # OpenClaw VM (hosts/mireo/openclaw-microvm.nix): nixpkgs flags it
    # because an LLM parses untrusted content with full system access.
    "openclaw-2026.10.5"
    # libolm (EOL, unmaintained upstream) linked by mautrix-whatsapp/
    # -discord in the communication microVM. Microvm guests share the
    # host pkgs instance, so the pin must live here, not in the guest.
    "olm-3.2.16"
  ];

  # --- Jellyfin media server (directly on mireo, no microVM) ---
  # Moved off the retired jellyfin guest (2026-12-24): state and cache now
  # live on the host rootfs (/var/lib/jellyfin, /var/cache/jellyfin,
  # nixpkgs defaults), reachable via Caddy (jellyfin/media.home.arpa ->
  # 127.0.0.1:8096, data/hosts/mireo/settings.nix). The library stays at
  # /data/Jellyfin — point the Jellyfin UI library there (the guest path
  # /media no longer exists). One-off data migration before first start:
  # copy the old guest volumes (/var/lib/microvms/jellyfin/*.img) into
  # /var/lib/jellyfin resp. /var/cache/jellyfin, or start fresh and rescan;
  # the images stay on disk until migrated. Software transcoding only,
  # as in the guest. The unit is /data-guarded like the old virtiofs share
  # (hosts/mireo/optional-data.nix).
  services.jellyfin.enable = true;

  # --- Tvheadend Kabel-TV (DVB-C via FRITZ!Box 6660 Cable SAT>IP) ---
  # Host service (modules/nixos/tvheadend.nix, vendored pkgs/tvheadend):
  # loopback only (127.0.0.1:9981/9982), exposed as https://tv.home.arpa
  # behind Caddy + ldap-guard (LLDAP login, settings.nix). One-time
  # setup after deploy: enable the SAT>IP server in the FritzBox UI
  # (Heimnetz → SAT>IP-Server), then run the Tvheadend wizard
  # (DVB-C network over the auto-discovered SAT>IP tuner + scan).
  lucy.services.tvheadend = {
    enable = true;
    # Static SAT>IP discovery: the FritzBox does not answer SSDP
    # M-SEARCH (verified from mireo), and loopback --bindaddr would
    # break Tvheadend's SSDP unicast socket anyway. The box serves
    # its SatIPServer description at /satipdesc.xml (DVBC-4, RTSP
    # verified live); Tvheadend fetches it hourly via --satip_xml.
    extraArgs = [
      "--satip_xml"
      "http://192.168.178.1:49000/satipdesc.xml"
    ];
  };

  # Retain the credential for the existing seeded Jellyfin account; the host
  # Mopidy service is replaced by the musicbox VM.
  sops.secrets."mopidy/jellyfin-password" = { };

  # --- Declarative Uptime Kuma monitors (authoritative API sync) ---
  # Targets verified live 2026-09-16 (only 2xx/3xx + reachable hosts).
  # Skipped deliberately: p53 (roaming), notifications (no channel yet).
  services.uptime-kuma-sync = {
    enable = true;
    apiUrl = "http://10.8.0.9:3001";
    username = "lucy";
    passwordFile = "/run/secrets/uptime-kuma/admin-password";
    # No SSO gateway anymore: Kuma's local login is the browser auth
    # (the technical API account above remains for reconciliation).
    disableLocalAuth = false;
    # Grouping/defaults the nixhearth module no longer bakes in:
    # monitors without an explicit group/dnsServer land here, and
    # status-page groups are ordered as listed.
    defaultGroup = "Homelab";
    groupOrder = [
      "Homelab"
      "Platform"
      "Apps"
      "Internet"
      "Remote"
    ];
    defaultDnsServer = "10.8.0.1";
    afterUnits = [ "microvm@uptime-kuma.service" ];
    statusPage.enable = true; # /status/homelab, public via status.helianthus.jetzt
    statusPage.slug = "homelab";
    statusPage.title = "Homelab Status";
    statusPage.description = "Self-hosted homelab on mireo: network, identity, apps and internet uplinks. Declarative via Nix.";
    statusPage.footerText = "Homelab / mireo / declarative via Nix";
    # Groups: Homelab (host/network) / Platform (identity, management,
    # observability, devops) / Apps (user-facing) / Internet / Remote.
    # Retired/sleeping guests (nanobot sleep mode, deleted stub VMs)
    # are deliberately NOT monitored — no false DOWNs.
    monitors = {
      # --- Homelab: host, network, storage ---
      mireo = {
        type = "ping";
        target = "10.8.0.1";
        tags.role = "host";
      };
      ssh-mireo = {
        type = "port";
        target = "10.8.0.1";
        port = 22;
        tags.role = "host";
      };
      nfs = {
        type = "port";
        target = "10.8.0.1";
        port = 2049;
        tags.role = "storage";
      };
      mireo-metrics = {
        type = "http";
        target = "http://10.8.0.1:9100/metrics";
        tags.role = "metrics";
      };
      ntp = {
        type = "ping";
        target = "10.8.0.11";
        tags.role = "network";
      };
      fritzbox = {
        type = "ping";
        target = "192.168.178.1";
        tags.role = "network";
      };
      ff-bb = {
        type = "ping";
        target = "10.8.0.193";
        tags.role = "network";
      };
      dns-host = {
        type = "ping";
        target = "10.8.0.30";
        tags.role = "network";
      };
      lan-dns = {
        type = "dns";
        target = "grafana.home.arpa";
        tags.role = "network";
      };
      lan-dns-adguard = {
        type = "dns";
        target = "music.home.arpa";
        dnsServer = "10.8.0.30";
        tags.role = "network";
      };
      # Unprotected browser ports accept mireo only. Kuma checks the TLS
      # entry/login pages rather than bypassing SSO from another guest.
      adguard = {
        type = "http";
        target = "https://adguard.home.arpa/";
        tags.role = "network";
      };
      adguard-dns-port = {
        type = "port";
        target = "10.8.0.30";
        port = 53;
        tags.role = "network";
      };
      # Kuma self-check on the app port (not the vhost: a VM cannot reach a
      # Caddy vhost resolving to its own IP — bridge hairpin kills the SYN).
      uptime-self = {
        type = "http";
        target = "http://10.8.0.9:3001/";
        tags.role = "monitoring";
      };
      uptime-kuma-app = {
        type = "http";
        target = "http://10.8.0.9:3001/";
        tags.role = "monitoring";
      };

      # --- Platform: identity, observability, management, devops ---
      wiki = {
        type = "http";
        target = "https://wiki.home.arpa/";
        group = "Apps";
        tags.role = "documentation";
      };
      grafana = {
        type = "http";
        target = "https://grafana.home.arpa/login";
        group = "Platform";
        tags.role = "metrics";
      };
      grafana-vhost = {
        type = "http";
        target = "http://grafana.home.arpa/";
        group = "Platform";
        tags.role = "metrics";
      };
      prometheus = {
        type = "http";
        target = "https://prometheus.home.arpa/";
        group = "Platform";
        tags.role = "metrics";
      };
      pocket-id = {
        type = "http";
        target = "https://pocket-id.home.arpa/";
        group = "Platform";
        tags.role = "identity";
      };
      lldap-ui = {
        type = "http";
        target = "https://lldap.home.arpa/";
        group = "Platform";
        tags.role = "identity";
      };
      pocket-id-port = {
        type = "port";
        target = "10.8.0.13";
        port = 1411;
        group = "Platform";
        tags.role = "identity";
      };
      ntfy = {
        type = "http";
        target = "http://ntfy.home.arpa/v1/health";
        group = "Platform";
        tags.role = "notifications";
      };
      attic = {
        type = "http";
        target = "https://attic.home.arpa/";
        group = "Platform";
        tags.role = "artifacts";
      };

      # --- Apps: media, gaming, documents, dashboards ---
      jellyfin = {
        type = "http";
        target = "http://10.8.0.1:8096/";
        group = "Apps";
        tags.role = "media";
      };
      # Loopback-only backend behind the ldap-guard vhost: probe the
      # HTTPS entry (401 without Basic auth still proves reachability,
      # same pattern as grafana-vhost).
      tvheadend = {
        type = "http";
        target = "https://tv.home.arpa/";
        group = "Apps";
        tags.role = "media";
      };
      # Phone PBX WebUI (loopback :8912 behind Caddy + ldap-guard):
      # probe the HTTPS vhost (401 without Basic auth still proves the
      # whole chain Asterisk WebUI -> Caddy is answering).
      phone = {
        type = "http";
        target = "https://phone.home.arpa/";
        group = "Apps";
        tags.role = "telephony";
      };
      cups = {
        type = "http";
        target = "http://10.8.0.6:631/";
        group = "Apps";
        tags.role = "printing";
      };
      cups-vhost = {
        type = "http";
        target = "http://cups.home.arpa/";
        group = "Apps";
        tags.role = "printing";
      };
      sshkeys = {
        type = "http";
        target = "http://10.8.0.7/";
        group = "Apps";
        tags.role = "keys";
      };
      minecraft = {
        type = "port";
        target = "10.8.0.1";
        port = 25565;
        group = "Apps";
        tags.role = "gaming";
      };
      # No nanobot monitor: the guest is in sleep mode (autostart=off),
      # so a monitor would be a permanent false DOWN.
      ollama = {
        type = "port";
        target = "10.8.0.1";
        port = 11434;
        group = "Platform";
        tags.role = "llm";
      };
      dash = {
        type = "http";
        target = "https://dash.home.arpa/";
        group = "Apps";
        tags.role = "dashboard";
      };
      dash-start = {
        type = "http";
        target = "http://start.home.arpa/";
        group = "Apps";
        tags.role = "dashboard";
      };
      # No mpd monitor: host Mopidy/MPD was replaced by the musicbox VM.
      music = {
        type = "http";
        target = "http://music.home.arpa/";
        group = "Apps";
        tags.role = "media";
      };

      # --- Internet / Remote ---
      internet = {
        type = "ping";
        target = "9.9.9.9";
        group = "Internet";
        tags.role = "uplink";
      };
      uplink-dns = {
        type = "dns";
        target = "google.com";
        dnsServer = "9.9.9.9";
        group = "Internet";
        tags.role = "uplink";
      };
      rustdesk-relay = {
        type = "port";
        target = "10.8.0.25";
        port = 21117;
        group = "Remote";
        tags.role = "remote-access";
      };
      # Public Tor ORPort on the gelbetasse VPS (SSH tunnel to mireo
      # loopback): DOWN until TCP 9001 is open in the VPS provider
      # firewall (see lucy.services.torRelay above).
      tor-relay = {
        type = "port";
        target = "gelbetasse.org";
        port = 9001;
        group = "Remote";
        tags.role = "tor-relay";
      };
    };
  };
  sops.secrets."uptime-kuma/admin-password" = { };
  # LLDAP retained ONLY as POSIX/SSSD directory for smolkitten (no app
  # auth — browser/protocol SSO is Pocket ID below). Its secrets feed the
  # lldap guest seed; sso/users/* aliases reuse the same encrypted keys as
  # password source for the provisioned local accounts (XMPP/soju/RADIUS).
  sops.secrets."lldap/admin-password" = { };
  sops.secrets."lldap/users/lucy" = { };
  sops.secrets."lldap/users/test" = { };
  # SSO/OIDC secrets (gateway + native OIDC clients re-enabled
  # 2027-01-01; Pocket-ID client secrets rotated via API, values in
  # hosts/mireo/secrets.yaml).
  sops.secrets."sso/oauth2-proxy-client-secret" = { };
  sops.secrets."pocket-id/static-api-key" = { };
  # Native-OIDC client secrets (clients created in Pocket ID).
  sops.secrets."grafana/oidc-client-secret" = { };
  sops.secrets."mastodon/oidc-client-secret" = { };
  # Vaultwarden guest ADMIN_TOKEN (argon2id hash migrated from the
  # gelbetasse Docker compose); rendered into the guest via the
  # vaultwarden-secrets share (hosts/mireo/vaultwarden-microvm.nix).
  sops.secrets."vaultwarden/admin-token" = { };
  sops.secrets."sso/users/lucy" = {
    key = "lldap/users/lucy";
  };
  sops.secrets."sso/users/test" = {
    key = "lldap/users/test";
  };
  # SSO gateway re-enabled 2027-01-01 (Pocket ID + oauth2-proxy):
  # browser UIs without native OIDC sit behind Caddy forward-auth;
  # apps with native OIDC (Grafana, Mastodon, Matrix) talk to Pocket ID
  # directly. Paperless stays out: its API-token clients have no
  # browser session (ldap-guard vhost with @apitoken bypass in
  # settings.nix).
  lucy.services.sso = {
    enable = true;
    protectedHosts = builtins.removeAttrs (import ../../network/sso-web.nix).gateway [
      "paperless.home.arpa"
    ];
  };

  # LDAP basic-auth guard for nanobot + musicbox (Caddy forward_auth on
  # https://nanobot.home.arpa and https://music.home.arpa, settings.nix):
  # binds to LLDAP as the user and requires admins|users membership.
  # Localhost only.
  systemd.services.ldap-guard = {
    description = "LDAP basic-auth guard for nanobot/musicbox (Caddy forward_auth)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      ExecStart = "${
        pkgs.python3.withPackages (ps: [ ps.ldap3 ])
      }/bin/python3 ${../../../scripts/ldap-guard.py} --bind-password-file /run/secrets/lldap/admin-password";
      Restart = "on-failure";
      RestartSec = 5;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadOnlyPaths = [ "/run/secrets/lldap" ];
    };
  };

  # --- Cuddles (Mastodon GLITCH EDITION, cuddles.jetzt) ---
  # Backend lives on mireo; public TLS terminates on the gelbetasse.org VPS
  # (Caddy + Let's Encrypt), which reverse-proxies here over Tailscale to
  # mireo's Caddy vhost `http://cuddles.jetzt` (Host header preserved). That
  # vhost serves /system/ media from disk, streams from the unix socket and
  # proxies everything else to Mastodon's web process on 127.0.0.1:3000.
  #
  # VPS steps (outside this repo):
  #   cuddles.jetzt  -> <mireo tailnet IP>:80   (Host header unchanged)
  # Pocket-ID OIDC re-enabled 2027-01-01 (client `cuddles`); local
  # password stays as break-glass. After the first local login, promote:
  #   mastodon-tootctl accounts modify <user> --role Owner
  # (set/rotate the local password via mastodon-tootctl accounts first).
  lucy.tailscale = {
    enable = true;
    authKeySecret = "tailscale/auth-key";
  };
  # :80 for VPS-terminated public web UIs, :443 so off-LAN tailnet clients
  # (p53) can reach Caddy's LAN-only vhosts such as Attic over Tailscale,
  # 25565/19132 for Minecraft, 64738 for Mumble (TCP+UDP; UDP list above).
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [
    80
    443
    64738
  ];
  # Caddy needs read access to /var/lib/mastodon/public-system (0750).
  users.groups.mastodon.members = [ "caddy" ];

  # Cachix Deploy pulls new generations from the meow binary cache.
  # /etc/cachix-agent.token must contain CACHIX_AGENT_TOKEN=... (sops).
  services.cachix-agent = {
    enable = true;
    credentialsFile = "/run/secrets/cachix/agent-token";
  };
  sops.secrets."cachix/agent-token" = { };

  services.postgresql.enable = true;

  # --- apt-cacher-ng on the host (10.8.0.1:3142) ---
  # The old aptcache VM (10.8.0.8) was retired 2026-10-05; caching now runs
  # here with an explicit config (upstream had CacheDir=/var/tmp). The static
  # lucy-ca apt repo is served separately via Caddy at https://apt.home.arpa/.
  lucy.services.aptCache.enable = true;

  # --- Aruba AP515 declarative management (modules/nixos/ap515.nix) ---
  # Desired Instant config (RADIUS profile, SSIDs, ARM radio) declared
  # here; ap515-apply (boot + 30min timer) renders and pushes it to the
  # AP. Prerequisite: sops key radius/ap515-admin-pw must match the AP
  # admin password (currently rejected by the device -- set a known
  # password on the AP once and store it there).
  lucy.services.ap515 = {
    enable = true;
    ipAddress = "10.8.0.141";
    # sops key names (nixhearth module requires them explicitly).
    adminPasswordSopsKey = "radius/ap515-admin-pw";
    radiusSopsKey = "radius/ap515-secret";
    radiusServer = {
      name = "nix2twink-radius";
      host = "10.8.0.37";
      port = 1812;
      acctPort = 1813;
    };
    ssids = [
      {
        profile = "nix2twink";
        essid = "nix2twink";
        type = "enterprise";
        authServer = "nix2twink-radius";
        # Enterprise clients are modern: 12 Mbit/s floor drops the
        # legacy <=11 Mbit/s rates (firmware default g-min 1) whose
        # airtime otherwise throttles the whole cell.
        gMinTxRate = 12;
        aMinTxRate = 12;
      }
      {
        profile = "AP-solut Vodka";
        essid = "AP-solut Vodka";
        type = "encrypted";
        # Transition SSID for legacy/weak devices: floor stays at
        # 6 Mbit/s (drops only 802.11b 1/2/5.5 rates), unlike the
        # enterprise SSID's 12 Mbit/s floor.
        gMinTxRate = 6;
        aMinTxRate = 6;
        # passphraseSopsKey stays null until the current PSK is stored
        # in sops (radius/ap515-psk-passphrase); null keeps the
        # AP-side passphrase untouched.
      }
      {
        profile = "freifunk-berlin";
        essid = "berlin.freifunk.net";
        type = "open";
        # Freifunk Berlin client SSID -- same open ESSID ff-bb
        # broadcasts (ch13/36). Wired extension, NOT radio mesh:
        # InstantOS cannot join the Falter 802.11s/OLSR mesh, so
        # clients here roam onto ff-bb by ESSID and their traffic
        # leaves the AP's free second port (enet1, wiredPort
        # downlink below) untagged into ff-bb's LAN segment,
        # landing them in the Freifunk client network -- never
        # in trusted br0.
        # Plain open-AP behaviour (no 802.11k/v/r) like Falter.
        vlan = 40;
        dot11k = false;
        dot11v = false;
        gMinTxRate = 6;
        aMinTxRate = 6;
      }
    ];
    # AP515 uplink (enet0): native VLAN 1 only (management .141 +
    # the homelab SSIDs untagged into br0). The Freifunk VLAN-40
    # leg does NOT trunk here -- it leaves via the free second
    # port (downlink below). Physical wiring (manual, once):
    # AP515 enet0 through its PoE injector -> mireo X550 port
    # enp2s0f0; ff-bb LAN port (NOT its WAN, which stays in the
    # switch) -> AP515 enet1. No second cable to mireo, no
    # mireo VLAN patch needed.
    wiredPort = {
      enable = true;
      profile = "trunk-homelab-freifunk";
      port = 0;
      nativeVlan = 1;
      allowedVlans = [ 1 ];
      # ff-bb hangs off the AP's free enet1 as untagged access
      # VLAN 40: frames between the Freifunk SSID (vlan 40) and
      # ff-bb's LAN segment are switched inside the AP, untagged
      # on the wire to ff-bb.
      downlink = {
        enable = true;
        profile = "freifunk-lan";
        port = 1;
        vlan = 40;
      };
    };
    radio = {
      # Dense-environment tuning for the single AP515 (multi-dwelling
      # Berlin scan, 2026-12-31: heavy 2.4 GHz occupancy incl. a
      # strong Freifunk node on ch13/36, 5 GHz UNII-3 effectively
      # free, AP itself on 11 + 149). ARM still chooses freely, but
      # only within sane sets: 2.4 GHz 1/6/11 (no overlapping side
      # channels) and 5 GHz non-DFS only (36-48 + 149-165; avoids
      # radar-driven DFS channel switches). fair-access stops a
      # distant low-rate client from eating disproportionate
      # airtime (note: the Instant UI flags ATF changes as
      # reboot-required; the push still stores the value). TX power
      # capped at 18 dBm instead of unrestricted 9..127, so the AP
      # neither blasts neighbouring cells nor creates sticky
      # clients. 80 MHz on 5 GHz (no 160 MHz) and prefer-higher-band
      # steering stay as they were.
      gChannels = [
        1
        6
        11
      ];
      aChannels = [
        36
        40
        44
        48
        149
        153
        157
        161
        165
      ];
      wideBands = [ "5ghz" ];
      support80mhz = true;
      support160mhz = false;
      bandSteering = "prefer-higher-band";
      airTimeFairness = "fair-access";
      minTxPower = 9;
      maxTxPower = 18;
      clientMatch = true;
    };
  };

  # --- ap515-webui public demo (modules/nixos/ap515-webui.nix) ---
  # Standalone Go binary (pkgs/ap515-webui from
  # github.com/flakesonnix/ap515-webui) in MOCK mode on loopback
  # :8915 -- in-memory AP, no AP contact, no secrets. Public at
  # https://ap515.gelbetasse.org (VPS TLS edge
  # hosts/gelbetasse/ap515.caddy -> mireo Caddy vhost in settings.nix).
  # Declarative lucy.services.ap515 above stays source of truth; the
  # demo's built-in default config is a snapshot and does not track
  # newer Nix-only options (gMinTxRate, wiredPort, freifunk SSID).
  lucy.services.ap515webui.enable = true;

  # --- iVentoy PXE on the host (ProxyDHCP, replaces Pixiecore) ---
  # dnsmasq stays the DHCP authority; iVentoy only contributes
  # next-server/bootfile and serves ISOs from /var/lib/iventoy/iso.
  # Mode is ProxyNet (not Proxy): it also snoops UDP 67 because
  # iPXE/QEMU clients never send a discover to 4011 (verified with
  # a VM boot test); it still never leases addresses. Without a
  # saved config.dat the service starts WebUI-only; open
  # https://iventoy.home.arpa once (SSO login, admins group; the
  # direct :26000 port is closed on br0), set server IP 10.8.0.1 + mode
  # ProxyNet (put at least one ISO in iso/ first), green start
  # button (saves data/config.dat), then `systemctl restart
  # iventoy` auto-runs with -R thereafter. Once /data is back, the
  # ISO dir can
  # move: replace /var/lib/iventoy/iso with a symlink to /data/iso.
  lucy.services.iventoy.enable = true;
  # Daily timer keeps Ubuntu/Debian/Fedora/NixOS/BSD ISOs in iso/ current (latest only).
  lucy.services.iventoy.autoFetchIsos = true;

  services.mastodon = {
    enable = true;
    # Glitch Edition package (native Pocket-ID OIDC since 2027-01-01).
    package = pkgs.mastodon-glitch;
    localDomain = "cuddles.jetzt";
    configureNginx = false; # Caddy on mireo owns :80; VPS terminates TLS
    enableUnixSocket = false; # web reachable via TCP from local Caddy
    webPort = 3000;
    webProcesses = 1; # single-user instance: 2nd puma worker was ~200-300M idle RSS (RAM audit 4)
    webThreads = 5;
    streamingProcesses = 1;
    smtp.fromAddress = "mastodon@cuddles.jetzt";
    # OIDC_CLIENT_SECRET via sops-rendered env file (template in
    # modules/nixos/mastodon.nix); never in the Nix store.
    extraEnvFiles = [ "/run/secrets/rendered/mastodon/oidc-env" ];
    extraConfig = {
      BIND = "0.0.0.0";
      # Glitch Edition: 10k chars instead of Mastodon's 500/5000 default.
      MAX_TOOT_CHARS = "10000";
      # SSO via Pocket ID OIDC (client `cuddles`, callback
      # https://cuddles.jetzt/auth/auth/openid_connect/callback).
      OIDC_ENABLED = "true";
      OIDC_CLIENT_ID = "cuddles";
      ONE_CLICK_SSO_LOGIN = "true";
      OMNIAUTH_ONLY = "false"; # local password form stays as break-glass
      SINGLE_USER_MODE = "true"; # no public signups
    };
  };

  # ── Homelab platform secrets ──────────────────────
  # Retired ldap/keycloak secret decls removed; their keys remain unused
  # in the encrypted secrets.yaml.
  # PostgreSQL databases
  sops.secrets."database/nextcloud" = { };
  sops.secrets."database/immich" = { };
  sops.secrets."database/paperless" = { };
  sops.secrets."database/hydra" = { };
  sops.secrets."database/woodpecker" = { };
  sops.secrets."database/matrix" = { };
  # Devops
  sops.secrets."devops/woodpecker-secret" = { };
  sops.secrets."devops/woodpecker-agent-secret" = { };
  sops.secrets."devops/woodpecker-grpc-secret" = { };
  sops.secrets."devops/github-oauth-client-id" = { };
  sops.secrets."devops/github-oauth-client-secret" = { };
  sops.secrets."devops/hydra-secret" = { };
  # Shared queue-runner/builder gRPC token (same value in p53's
  # secrets.yaml; builder side is data/hosts/p53/services.nix decl).
  sops.secrets."devops/hydra-builder-token" = { };
  # Staged by hydra-secrets-setup in the devops VM (/run/hydra-secrets/);
  # without the decl sops-nix never decrypts it onto the share and
  # hydra-secrets-setup dies -> hydra-server/queue-runner never start.
  sops.secrets."devops/hydra-admin-password" = { };
  # Registry
  sops.secrets."registry/auth" = { };
  # Matrix
  sops.secrets."matrix/registration_shared_secret" = { };
  sops.secrets."matrix/macaroon_secret" = { };
  sops.secrets."matrix/form_secret" = { };
  # ntfy
  sops.secrets."ntfy/admin-token" = { };
  # Backups
  sops.secrets."backup/postgres" = { };
  sops.secrets."backup/hydra" = { };
  sops.secrets."backup/nextcloud" = { };
  # restic repo password for the gelbetasse Stalwart backup
  # (hosts/mireo/stalwart-backup.nix runs as lucy).
  sops.secrets."backup/stalwart" = {
    owner = "lucy";
  };
  # Nextcloud admin
  sops.secrets."database/nextcloud-admin" = { };
  # Attic binary cache token secret (artifacts VM, environmentFile).
  sops.secrets."artifacts/attic-env" = { };
}
