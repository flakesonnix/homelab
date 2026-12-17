# Browser backends are reachable only through mireo's TLS/auth gateway.
# Apply to INPUT and FORWARD: nixarr DNAT crosses FORWARD, not INPUT.
ports:
{ lib, ... }:
let
  portList = lib.concatMapStringsSep "," toString ports;
  setup = binary: source: ''
    ${binary} -N ldap-web-only 2>/dev/null || true
    ${binary} -F ldap-web-only
    ${binary} -A ldap-web-only -i lo -j RETURN
    ${binary} -A ldap-web-only -s ${source} -j RETURN
    ${binary} -A ldap-web-only -p tcp -m multiport --dports ${portList} -j DROP
    ${binary} -A ldap-web-only -j RETURN
    for chain in INPUT FORWARD; do
      ${binary} -C "$chain" -j ldap-web-only 2>/dev/null || ${binary} -I "$chain" 1 -j ldap-web-only
    done
  '';
in
{
  networking.firewall.extraCommands =
    setup "iptables -w" "10.8.0.1/32" + setup "ip6tables -w" "fd00:cafe:1::1/128";
  networking.firewall.extraStopCommands = ''
    for binary in iptables ip6tables; do
      for chain in INPUT FORWARD; do
        $binary -w -D "$chain" -j ldap-web-only 2>/dev/null || true
      done
      $binary -w -F ldap-web-only 2>/dev/null || true
      $binary -w -X ldap-web-only 2>/dev/null || true
    done
  '';
}
