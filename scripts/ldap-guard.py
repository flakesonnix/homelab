#!/usr/bin/env python3
"""Minimal LDAP basic-auth guard for Caddy forward_auth (nanobot, musicbox).

The homelab SSO gateway (Pocket ID oauth2-proxy) is retired, so web
UIs that need an LDAP login in front get this instead: Caddy calls
GET /auth with the browser's Basic credentials; we bind to LLDAP as
the user (password check) and require membership in admins|users.
On success: 200 + Remote-User/Remote-Groups headers. Otherwise 401.

Bind (search) credentials come from --bind-password-file (a sops
secret rendered on mireo, e.g. /run/secrets/lldap/admin-password).
"""

import argparse
import base64
import re
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from ldap3 import Connection, Server, Tls

# LDAPS (LLDAP guest serves 6360 with its cert). CERT_NONE still
# encrypts the credential exchange (no cleartext passwords on br0);
# pinning the LLDAP cert on the host is a follow-up.
SERVER = Server(
    "ldaps://10.8.0.12:6360",
    get_info=None,
    tls=Tls(validate=ssl.CERT_NONE),
)
BASE = "dc=home,dc=arpa"
BIND_DN = "uid=admin,ou=people,dc=home,dc=arpa"
ALLOWED_GROUPS = ("admins", "users")
# UIDs are interpolated into a DN: only accept plain uid characters.
USERNAME_RE = re.compile(r"^[a-z0-9._-]{1,64}$")


def check_credentials(username: str, password: str, bind_pw: str):
    """Return the user's allowed groups, or None if not authenticated."""
    if not USERNAME_RE.match(username) or not password or len(password) > 256:
        return None
    user_dn = f"uid={username},ou=people,{BASE}"
    # 1. Verify the password by binding as the user.
    try:
        user_conn = Connection(
            SERVER, user_dn, password, auto_bind=True, receive_timeout=5
        )
        user_conn.unbind()
    except Exception:
        return None
    # 2. Collect group memberships with the read-only bind.
    try:
        admin = Connection(
            SERVER, BIND_DN, bind_pw, auto_bind=True, receive_timeout=5
        )
        groups = []
        for group in ALLOWED_GROUPS:
            admin.search(
                f"ou=groups,{BASE}",
                f"(&(objectClass=groupOfNames)(cn={group}))",
                attributes=["member"],
            )
            for entry in admin.entries:
                members = [str(m) for m in entry["member"]]
                if user_dn in members:
                    groups.append(group)
        admin.unbind()
    except Exception:
        return None
    return groups or None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind-password-file", required=True)
    parser.add_argument("--listen", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9099)
    parser.add_argument("--realm", default="homelab-ldap")
    args = parser.parse_args()

    with open(args.bind_password_file) as f:
        bind_pw = f.read().strip()

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802 - http.server naming
            self.handle_auth()

        def do_POST(self):  # noqa: N802
            self.handle_auth()

        def handle_auth(self):
            auth = self.headers.get("Authorization", "")
            username = password = ""
            if auth.startswith("Basic "):
                try:
                    decoded = base64.b64decode(auth[6:]).decode()
                    username, _, password = decoded.partition(":")
                except Exception:
                    pass
            groups = check_credentials(username, password, bind_pw) if username else None
            if groups:
                self.send_response(200)
                self.send_header("Remote-User", username)
                self.send_header("Remote-Groups", ",".join(groups))
                self.end_headers()
            else:
                self.send_response(401)
                self.send_header("WWW-Authenticate", f'Basic realm="{args.realm}", charset="UTF-8"')
                self.end_headers()

        def log_message(self, fmt, *args):  # keep journal quiet
            sys.stderr.write("ldap-guard: %s\n" % (fmt % args))

    ThreadingHTTPServer((args.listen, args.port), Handler).serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
