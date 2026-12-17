"""Translate soju's loopback HTTP authentication into LLDAP user binds."""

import base64
import binascii
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from ldap3 import Connection, Server
from ldap3.core.exceptions import LDAPException
from ldap3.utils.dn import escape_rdn


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        # Never log Authorization headers or credentials.
        pass

    def do_POST(self):
        status = 403
        try:
            scheme, encoded = self.headers.get("Authorization", "").split(" ", 1)
            if scheme.lower() != "basic":
                raise ValueError("unsupported authentication")
            credentials = base64.b64decode(encoded, validate=True).decode("utf-8")
            username, password = credentials.split(":", 1)
            if not username or not password or len(username) > 256 or len(password) > 4096:
                raise ValueError("invalid credentials")
            dn = f"uid={escape_rdn(username)},ou=people,dc=home,dc=arpa"
            server = Server(os.environ["LDAP_HOST"], port=int(os.environ["LDAP_PORT"]), connect_timeout=5)
            conn = Connection(server, user=dn, password=password, receive_timeout=5)
            try:
                conn.open()
                status = 200 if conn.bind() else 403
            finally:
                conn.unbind()
        except (ValueError, UnicodeError, binascii.Error):
            pass
        except (LDAPException, OSError):
            status = 503
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()


ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("AUTH_PORT", "18390"))), Handler).serve_forever()
