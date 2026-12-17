# Shared by the I2P guest and its offline NixOS test.
{ lib, pkgs, ... }:
let
  # nixpkgs' binary package does not install these; verified reseeding needs
  # the trust anchors shipped with the exact same upstream source release.
  certificates = pkgs.runCommand "i2pd-certificates" { } ''
    cp -r ${pkgs.i2pd.src}/contrib/certificates "$out"
  '';
in
{
  users.groups.i2pd = { };
  users.users.i2pd = {
    isSystemUser = true;
    group = "i2pd";
  };
  # A mounted data volume needs a stable user, not DynamicUser's private
  # state-directory indirection. Keep both router and website keys on it.
  systemd.services.i2pd.serviceConfig = {
    DynamicUser = lib.mkForce false;
    StateDirectoryMode = "0700";
    UMask = "0077";
  };

  services.i2pd = {
    enable = true;
    gracefulShutdown = false; # Do not delay a homelab rebuild by ten minutes.
    settings = {
      port = 17442;
      ipv4 = true;
      ipv6 = false; # The guest uses IPv4 NAT; no delegated IPv6 default route.
      bandwidth = 256; # KB/s, not an unlimited relay.
      share = 50;
      floodfill = false;
      loglevel = "warn";
      certsdir = "${certificates}";
      upnp.enabled = false; # Never create router port forwards implicitly.
      reseed.verify = true;
      http = {
        enabled = true;
        address = "127.0.0.1";
        port = 7070;
        strictheaders = true;
        hostname = "localhost";
      };
      httpproxy = {
        enabled = true;
        address = "::"; # Dual-stack; source allowlists below cover both.
        port = 4444;
        outproxy = ""; # I2P only: no implicit clearnet exit.
      };
      socksproxy = {
        enabled = true;
        address = "::";
        port = 4447;
        outproxy.enabled = false;
      };
      sam.enabled = false;
      bob.enabled = false;
      i2cp.enabled = false;
      i2pcontrol.enabled = false;
    };
    serverTunnels.startpage = {
      type = "http";
      host = "127.0.0.1";
      port = 8080;
      inport = 80;
      hostoverride = "localhost";
      keys = "startpage-keys.dat";
      signaturetype = "ED25519-SHA512";
      inbound.length = 3;
      outbound.length = 3;
    };
  };

  # Do not use allowedTCPPorts for proxies: a globally routed guest address
  # must not turn them into open proxies. Forwarded HTTP headers cannot
  # influence these kernel source-address checks.
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -p tcp -s 10.8.0.0/24 -m multiport --dports 4444,4447 -j nixos-fw-accept
    ip6tables -w -A nixos-fw -p tcp -s fd00:cafe:1::/64 -m multiport --dports 4444,4447 -j nixos-fw-accept
  '';

  services.caddy = {
    enable = true;
    # This independent origin contains no LAN inventory, login portal,
    # reverse proxy, external resources or administrative routes.
    virtualHosts."http://:8080".extraConfig = ''
      bind 127.0.0.1
      root * ${pkgs.writeTextDir "index.html" ''
        <!doctype html>
        <html lang="de">
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Willkommen im I2P</title>
        <h1>Willkommen im I2P</h1>
        <p>Diese statische Startseite ist über das I2P-Netz erreichbar.</p>
        <p>Hier werden keine internen Dienste oder Verwaltungsoberflächen angeboten.</p>
        </html>
      ''}
      header {
        Content-Security-Policy "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
        Referrer-Policy no-referrer
        X-Content-Type-Options nosniff
      }
      file_server
    '';
  };
}
