{
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types mkForce;
  inherit (import ./types.nix { inherit lib; }) checked siteSpec deviceSpec;
in
{
  # ── mkDNSRecord ─────────────────────────────────────────
  # Generates a dnsmasq host-record entry.
  mkDNSRecord =
    {
      name,
      ip,
      domain ? "home.arpa",
      ...
    }:
    "${name}.${domain},${name},${ip},fd00:cafe:1::${builtins.elemAt (lib.splitString "." ip) 3}";

  # ── mkDNSZone ───────────────────────────────────────────
  # Generates dnsmasq configuration from a set of host records.
  mkDNSZone =
    {
      domain,
      hosts,
      ...
    }:
    {
      inherit domain;
      expand-hosts = true;
      local = "/${domain}/";
      host-record = hosts;
    };

  # ── mkAdGuardHome ───────────────────────────────────────
  # Generates AdGuard Home DNS configuration declaratively.
  mkAdGuardHome =
    {
      domain,
      upstream,
      blocklists ? [ ],
      ...
    }:
    {
      services.adguardhome = {
        enable = true;
        hostname = domain;
        tls = {
          enabled = true;
          port = 443;
        };
        dns = {
          bindHosts = [ "0.0.0.0:53" ];
          inherit upstream blocklists;
        };
      };
    };

  # ── mkNetworkDevice ─────────────────────────────────────
  # Generates a network device entry from a device spec.
  mkNetworkDevice =
    spec:
    let
      s = checked deviceSpec spec;
    in
    {
      inherit (s)
        name
        site
        role
        manufacturer
        model
        interfaces
        addresses
        tags
        snmpCommunity
        ;
    };

  # ── mkNetworkSite ───────────────────────────────────────
  # Generates a network site VLAN configuration.
  mkNetworkSite =
    spec:
    let
      s = checked siteSpec spec;
    in
    {
      inherit (s)
        name
        vlan
        gateway
        prefix
        dns
        ;
    };

  # ── mkSNMPConfig ────────────────────────────────────────
  # Generates net-snmp configuration from a list of SNMP specs.
  mkSNMPConfig =
    {
      community,
      devices,
      ...
    }:
    {
      services.net-snmp = {
        enable = true;
        readonlyCommunity = community;
        extraConfig = ''
          rocommunity ${community}
        '';
      };
    };
}
