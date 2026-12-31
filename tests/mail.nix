{
  pkgs,
  lib,
  self,
  ...
}:
let
  host = self.nixosConfigurations.mireo.config;
  guest = host.microvm.vms.mail.config.config;
  cfg = guest.services.stalwart;
  listenerBinds = lib.flatten (lib.mapAttrsToList (_: l: l.bind) cfg.settings.server.listener);
  hasBind = p: builtins.elem "0.0.0.0:${toString p}" listenerBinds;
  postfixFragment = builtins.readFile ../hosts/gelbetasse/mail-postfix.cf;
  tunnelExec = host.systemd.services.mail-gelbetasse-tunnel.serviceConfig.ExecStart;
  backupScript = host.systemd.services.mail-backup.script;
in
# Guest shape: Stalwart (RocksDB) on its own volume, autostart gated on
# the VPS→VM data migration (hosts/mireo/mail-microvm.nix header).
assert host.microvm.vms.mail.autostart == false;
assert guest.networking.hostName == "mail";
assert guest.microvm.mem == 1024;
assert guest.microvm.vcpu == 2;
assert guest.networking.firewall.allowedTCPPorts == [ 22 ];
# Mail ports: guest firewall accepts them only from mireo itself (.1);
# every public path arrives via the host tunnel from .1.
assert lib.hasInfix "--dport 993 -j nixos-fw-accept" guest.networking.firewall.extraCommands;
assert lib.hasInfix "-s 10.8.0.1" guest.networking.firewall.extraCommands;
assert lib.hasInfix "-s fd00:cafe:1::1" guest.networking.firewall.extraCommands;
# (volume user/group are stripped from microvm.volumes by mk-microvm.nix;
# they only materialize as the guest tmpfiles ownership rule)
assert builtins.any (
  v: v.image == "mail-data.img" && v.mountPoint == "/var/lib/stalwart-mail" && v.size == 4096
) guest.microvm.volumes;
assert guest.users.users.stalwart-mail.isSystemUser;
# Stalwart config: RocksDB at the VPS-compatible data/ subdir, TLS via
# staged cert files, no plaintext IMAP/POP3 listeners.
assert cfg.enable;
assert cfg.stateVersion == "25.11";
assert cfg.settings.server.hostname == "mail.gelbetasse.org";
assert cfg.settings.store.db.path == "/var/lib/stalwart-mail/data";
assert cfg.settings.certificate.mail.cert == "%{file:/var/lib/stalwart-mail/tls/cert.pem}%";
assert hasBind 25;
assert hasBind 465;
assert hasBind 587;
assert hasBind 993;
assert hasBind 995;
assert hasBind 4190;
assert hasBind 8080;
assert !hasBind 143;
assert !hasBind 110;
assert cfg.settings.server.listener.imaps.tls.implicit == true;
assert cfg.settings.server.listener.submissions.tls.implicit == true;
assert cfg.settings.server.listener.pop3s.tls.implicit == true;
assert builtins.elem "stalwart.service" guest.systemd.services.mail-tls-setup.requiredBy;
# Outbound fallback pair: guest port 25 DNATs to the relay tunnel
# endpoint; tunnel down ⇒ Stalwart queues outbound in RocksDB.
assert lib.hasInfix "DNAT --to-destination 10.8.0.1:2525"
  guest.systemd.services.mail-outbound-relay.script;
assert lib.hasInfix "ip6tables" guest.systemd.services.mail-outbound-relay.script;
# Public path: one supervised tunnel (client ports end-to-end, inbound
# relay on VPS loopback 2524, outbound relay on host 2525).
assert lib.hasInfix "-R ':993:10.8.0.42:993'" tunnelExec;
assert lib.hasInfix "-R ':587:10.8.0.42:587'" tunnelExec;
assert lib.hasInfix "-R '127.0.0.1:2524:10.8.0.42:25'" tunnelExec;
assert lib.hasInfix "-L '10.8.0.1:2525:127.0.0.1:2525'" tunnelExec;
assert host.systemd.services.mail-gelbetasse-tunnel.serviceConfig.Restart == "always";
# Relay listen port is VM-only on the trusted LAN bridge.
assert lib.hasInfix "dport 2525" host.networking.nftables.tables."mail-relay-guard".content;
assert lib.hasInfix "saddr != 10.8.0.42" host.networking.nftables.tables."mail-relay-guard".content;
# TLS cert sync from the VPS Caddy store (12h, restart-on-change precedes
# the guest via the tls-setup staging service above).
assert lib.hasInfix "mail.gelbetasse.org" host.systemd.services.mail-certificates.script;
assert host.systemd.timers.mail-certificates.timerConfig.OnUnitActiveSec == "12h";
assert lib.hasInfix "mail.gelbetasse.org" (builtins.readFile ../hosts/gelbetasse/mail.caddy);
# VPS front: postfix spools inbound when mireo is unreachable, then
# relays via tunnel 2524; outbound relay on loopback 2525.
assert lib.hasInfix "relay_domains = gelbetasse.org" postfixFragment;
assert lib.hasInfix "[127.0.0.1]:2524" postfixFragment;
assert lib.hasInfix "127.0.0.1:2525 inet" postfixFragment;
# Backup: cold snapshot of the guest, restic locally + encrypted copy
# on gelbetasse, reusing the existing sops restic password.
assert lib.hasInfix "root@10.8.0.42" backupScript;
assert lib.hasInfix "systemctl stop stalwart" backupScript;
assert lib.hasInfix "restic -r \"$local_repo\" backup" backupScript;
assert lib.hasInfix "sftp:root@gelbetasse.org:/var/lib/restic/mail-repo" backupScript;
assert lib.hasInfix "restic copy" backupScript;
assert lib.hasInfix "--tag mail-vm" backupScript;
assert host.systemd.timers.mail-backup.timerConfig.Persistent;
assert host.sops.secrets."backup/stalwart".owner == "lucy";
pkgs.runCommand "mail-check" { } ''
  touch "$out"
''
