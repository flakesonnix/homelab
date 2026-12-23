#!/usr/bin/env python3
"""Minimal LDAP basic-auth guard for Caddy forward_auth (nanobot, musicbox).

The homelab SSO gateway (Pocket ID oauth2-proxy) is retired, so web
UIs that need an LDAP login in front get this instead: Caddy calls
GET /auth with the browser's Basic credentials; we bind to LLDAP as
the user (password check) and require membership in admins|users.
On success: 200 + Remote-User header. Otherwise 401 + Basic prompt.

Bind (search) credentials come from --bind-password-file (a sops
secret rendered on mireo, e.g. /run/secrets/lldap/admin-password).
"""

import argparse
import base64
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from ldap3 import ALL, Connection, Server

SERVER = "ldap://10.8.0.12:3890"
BASE = "dc=home,dc=arpa"
BIND_DN = "uid=admin,ou=people,dc=home,dc=arpa"
ALLOWED_GROUPS = ("admins", "users")


def check_credentials(username: str, password: str, bind_pw: str) -> bool:
    if not username or not password:
        return False
    user_dn = f"uid={username},ou=people,{BASE}"
    # 1. Verify the password by binding as the user.
    try:
        user_conn = Connection(Server(SERVER, get_info=None), user_dn, password, auto_bind=True)
        user_conn.unbind()
    except Exception:
        return False
    # 2. Verify group membership with the read-only bind.
    try:
        admin = Connection(
            Server(SERVER, get_info=ALL), BIND_DN, bind_pw, auto_bind=True
        )
        for group in ALLOWED_GROUPS:
            admin.search(
                f"ou=groups,{BASE}",
                f"(&(objectClass=groupOfNames)(cn={group}))",
                attributes=["member"],
            )
            for entry in admin.entries:
                members = [str(m) for m in entry["member"]]
                if user_dn in members:
                    admin.unbind()
                    return True
        admin.unbind()
    except Exception:
        return False
    return False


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
            if username and check_credentials(username, password, bind_pw):
                self.send_response(200)
                self.send_header("Remote-User", username)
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
