"""Translate soju's loopback HTTP authentication into local password files.

Same HTTP auth-hook protocol as the former LDAP variant: POST with a
Basic Authorization header, 200 on success, 403 on failure, empty body.
The expected password for a user is read from
$SOJU_PASSWORD_DIR/<username> (default /run/secrets/sso/users/<username>);
a missing file fails closed. Comparison is constant-time.
"""

import base64
import binascii
import hmac
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def expected_password(username):
    """Return the staged password bytes for username, or None (fail closed)."""
    # Reject anything that could escape the password directory.
    if (
        not username
        or username in (".", "..")
        or "/" in username
        or "\\" in username
        or "\x00" in username
    ):
        return None
    password_dir = Path(os.environ.get("SOJU_PASSWORD_DIR", "/run/secrets/sso/users"))
    try:
        stored = (password_dir / username).read_bytes()
    except OSError:
        return None
    # Staged files may carry a trailing newline; the password itself
    # is compared exactly as presented.
    return stored.rstrip(b"\r\n")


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
            expected = expected_password(username)
            if expected is not None and hmac.compare_digest(
                expected, password.encode("utf-8")
            ):
                status = 200
        except (ValueError, UnicodeError, binascii.Error):
            pass
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()


ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("AUTH_PORT", "18390"))), Handler).serve_forever()
