# Shared skeleton for the gelbetasse-Caddy TLS cert sync services
# (mail, XMPP/prosody, radius): fetch crt+key per domain from the VPS
# Caddy store over SSH (as runuser lucy, whose key is authorized there),
# validate hostname/expiry and cert↔key match, install atomically
# (cmp → install .new → mv), restart a unit only on change.
#
# Usage (from a NixOS module):
#   systemd.services.<name> =
#     (mkCertSync { ... }).systemd.services.<name>;
#   systemd.timers.<name> =
#     (mkCertSync { ... }).systemd.timers.<name>;
# (bind the call in a let if both are needed).
#
# destName templates: {domain} = full domain, {short} = first label
# (mail.gelbetasse.org → mail), {ext} = crt|key.
# Returns { systemd.services.<name>; systemd.timers.<name>; }.
{ pkgs, lib }:
{
  name,
  description,
  certs, # list of { domain, checkHost ? domain, destName } — destName is a template: "{domain}.{ext}" or "{ext}.pem"
  destDir,
  dirMode ? "0750",
  dirOwner ? null,
  dirGroup ? null,
  fileMode ? "0640",
  fileOwner ? null,
  fileGroup ? null,
  restartCommand, # bash snippet run when any installed file changed; may reference $changed
  path ? [
    pkgs.coreutils
    pkgs.diffutils
    pkgs.openssh
    pkgs.openssl
    pkgs.systemd
    pkgs.util-linux
  ],
  sshUser ? "lucy",
  sshHost ? "gelbetasse.org",
}:
let
  inherit (lib)
    concatMapStringsSep
    optionalString
    replaceStrings
    ;
  ownGroup =
    owner: group:
    optionalString (owner != null) " -o ${owner}" + optionalString (group != null) " -g ${group}";
  destFor =
    cert: ext:
    "${destDir}/${
      replaceStrings
        [ "{domain}" "{short}" "{ext}" ]
        [
          cert.domain
          (builtins.head (lib.splitString "." cert.domain))
          ext
        ]
        cert.destName
    }";
  certBase =
    domain:
    "/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${domain}/${domain}";

  fetchValidate = concatMapStringsSep "\n" (cert: ''
    base="${certBase cert.domain}"
    for ext in crt key; do
      runuser -u ${sshUser} -- ${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes root@${sshHost} "cat $base.$ext" > "$tmp/${cert.domain}.$ext"
    done
    openssl x509 -in "$tmp/${cert.domain}.crt" -noout -checkhost ${cert.checkHost or cert.domain} -checkend 86400 >/dev/null
    openssl x509 -in "$tmp/${cert.domain}.crt" -noout -pubkey > "$tmp/cert.pub"
    openssl pkey -in "$tmp/${cert.domain}.key" -pubout > "$tmp/key.pub"
    cmp -s "$tmp/cert.pub" "$tmp/key.pub"
  '') certs;

  installCerts = concatMapStringsSep "\n" (
    cert:
    concatMapStringsSep "\n"
      (ext: ''
        dest="${destFor cert ext}"
        if ! cmp -s "$tmp/${cert.domain}.${ext}" "$dest" 2>/dev/null; then
          install -m ${fileMode}${ownGroup fileOwner fileGroup} "$tmp/${cert.domain}.${ext}" "$dest.new"
          mv -f "$dest.new" "$dest"
          changed=1
        fi
      '')
      [
        "crt"
        "key"
      ]
  ) certs;
in
{
  systemd.services.${name} = {
    inherit description;
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    inherit path;
    script = ''
      set -eu
      install -d -m ${dirMode}${ownGroup dirOwner dirGroup} ${destDir}
      tmp=$(mktemp -d ${destDir}/.certs.XXXXXXXX)
      trap 'rm -rf "$tmp"' EXIT
      ${fetchValidate}
      changed=0
      ${installCerts}
      if [ "$changed" = 1 ]; then
        ${restartCommand}
      fi
    '';
  };

  systemd.timers.${name} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "12h";
    };
  };
}
