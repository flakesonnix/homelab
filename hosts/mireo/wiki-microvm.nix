# File-backed homelab wiki; TLS and LDAP stay on mireo's existing gateway.
{ pkgs, ... }:
{
  imports = [
    (import ./mk-microvm.nix {
      name = "wiki";
      ip = (import ./vm-ips.nix).wiki;
      mem = 384; # RAM audit 3 (2026-12-16): guest used 120M, avail 336M of 456M
      vcpu = 1;
      tcpPorts = [
        22
        8080
      ];
      volumes = [
        {
          image = "wiki-data.img";
          mountPoint = "/var/lib/dokuwiki";
          size = 4096;
          user = "dokuwiki";
          group = "caddy";
        }
      ];
      config.imports = [ ./wiki-service.nix ];
    })
  ];

  systemd.services.wiki-host-keys = {
    description = "Provision stable SSH host keys for the wiki guest";
    requiredBy = [ "microvm-virtiofsd@wiki.service" ];
    before = [ "microvm-virtiofsd@wiki.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -eu
      dir=/var/lib/microvms/wiki/ssh-host-keys
      install -d -m 0700 "$dir"
      if [ ! -s "$dir/ssh_host_ed25519_key" ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f "$dir/ssh_host_ed25519_key"
      fi
    '';
  };
}
