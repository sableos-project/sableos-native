#!/usr/bin/env python3
"""Owner-only desktop OAuth qualification launcher; no token storage or printing."""
import argparse
import base64
import hashlib
import hmac
import http.server
import json
import re
import secrets
import subprocess
import time
import urllib.parse
import urllib.request
import webbrowser
from pathlib import Path

PREFIX = "https://www.googleapis.com/auth/googlehealth."
SCOPES = frozenset(PREFIX + item for item in (
    "activity_and_fitness.readonly", "health_metrics_and_measurements.readonly", "sleep.readonly",
))
AUTH = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN = "https://oauth2.googleapis.com/token"
LIMIT = 16_384


class Hold(Exception):
    """Fixed diagnostic only; never propagate a provider error body."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise Hold("TOKEN_REDIRECT")


def credentials(path):
    with path.open("rb") as stream:
        raw = stream.read(LIMIT + 1)
    if len(raw) > LIMIT:
        raise Hold("CLIENT_SIZE")
    client = json.loads(raw)["installed"]
    client_id, secret = client["client_id"], client.get("client_secret", "")
    if not isinstance(client_id, str) or not client_id.endswith(".apps.googleusercontent.com"):
        raise Hold("DESKTOP_CLIENT_REQUIRED")
    if not isinstance(secret, str) or len(secret) > 512:
        raise Hold("CLIENT_FORMAT")
    return client_id, secret


def auth_url(client, redirect, state, verifier):
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    fields = {"client_id": client, "redirect_uri": redirect, "response_type": "code",
              "scope": " ".join(sorted(SCOPES)), "state": state, "code_challenge": challenge,
              "code_challenge_method": "S256", "access_type": "online", "prompt": "consent"}
    return AUTH + "?" + urllib.parse.urlencode(fields)


def callback(path, host, expected_host, state):
    target = urllib.parse.urlsplit(path)
    if target.path != "/" or target.netloc or target.scheme or host != expected_host:
        return None
    query = urllib.parse.parse_qs(target.query, max_num_fields=12)
    actual = query.get("state", [])
    if len(actual) != 1 or not hmac.compare_digest(actual[0].encode(), state.encode()):
        return None
    codes = query.get("code", [])
    if "error" in query or len(codes) != 1 or not 0 < len(codes[0]) <= 4096:
        raise Hold("CONSENT_NOT_GRANTED")
    return codes[0]


class Loopback(http.server.HTTPServer):
    def get_request(self):
        conn, address = super().get_request()
        conn.settimeout(3)
        return conn, address

    def handle_error(self, request, client_address):
        # Default server traceback may contain callback contents.
        pass


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # No authorization code, URL, or headers in logs.

    def do_GET(self):
        try:
            code = callback(self.path, self.headers.get("Host"), self.server.host, self.server.state)
            self.server.code = code
            self.respond(200 if code else 400)
        except (Hold, ValueError):
            self.server.denied = True
            self.respond(400)

    def respond(self, status):
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(b"Return to Sable Health on your computer.")


def obtain_code(client, verifier, state):
    with Loopback(("127.0.0.1", 0), Handler) as server:
        server.host = f"127.0.0.1:{server.server_port}"
        server.state, server.code, server.denied = state, None, False
        server.timeout = 1
        # Loopback is only a local callback; Google auth and data use HTTPS.
        redirect = "http://" + server.host + "/"
        if not webbrowser.open(auth_url(client, redirect, state, verifier)):
            raise Hold("SYSTEM_BROWSER_UNAVAILABLE")
        deadline = time.monotonic() + 180
        while not server.code and not server.denied and time.monotonic() < deadline:
            server.handle_request()
        if not server.code:
            raise Hold("NO_AUTHORIZATION")
        return server.code, redirect


def exchange(client, secret, code, redirect, verifier):
    fields = {"client_id": client, "code": code, "redirect_uri": redirect,
              "code_verifier": verifier, "grant_type": "authorization_code"}
    if secret:
        fields["client_secret"] = secret
    request = urllib.request.Request(TOKEN, data=urllib.parse.urlencode(fields).encode(),
                                     headers={"Content-Type": "application/x-www-form-urlencoded"})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    with opener.open(request, timeout=15) as response:
        raw = response.read(LIMIT + 1)
    if len(raw) > LIMIT:
        raise Hold("TOKEN_RESPONSE_SIZE")
    return validated_token(json.loads(raw))


def validated_token(result):
    token = result.get("access_token")
    if (result.get("token_type", "").lower() != "bearer"
            or not isinstance(token, str) or not re.fullmatch(r"[A-Za-z0-9._~-]{1,4096}", token)):
        raise Hold("TOKEN_FORMAT")
    if frozenset(result.get("scope", "").split()) != SCOPES:
        raise Hold("READ_ONLY_SCOPE_MISMATCH")
    return token.encode("ascii")


def launch(client_file, app):
    if not app.is_file():
        raise Hold("NATIVE_BINARY_REQUIRED")
    client, secret = credentials(client_file)
    verifier, state = secrets.token_urlsafe(48), secrets.token_urlsafe(32)
    print("Google Health read-only: activity, heart metrics and sleep. No writes or token storage.", flush=True)
    code, redirect = obtain_code(client, verifier, state)
    token = exchange(client, secret, code, redirect, verifier)
    # Bytes cross an anonymous stdin pipe only. Never argv, env, file, or logs.
    return subprocess.run([str(app.resolve()), "--google-health-session"], input=token, check=False).returncode


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", required=True, type=Path)
    parser.add_argument("--app", required=True, type=Path)
    args = parser.parse_args()
    try:
        return launch(args.client, args.app)
    except Hold as exc:
        print("HOLD_SH_N1:", str(exc))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("HOLD_SH_N1: LOCAL_OR_PROVIDER_ERROR")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
