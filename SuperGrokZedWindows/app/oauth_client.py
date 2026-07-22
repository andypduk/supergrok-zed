"""xAI OAuth 2.0 PKCE — browser login with loopback callback on 127.0.0.1:56121."""

from __future__ import annotations

import base64
import hashlib
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Callable

from app.models import OAuthTokens

CLIENT_ID = "b1a00492-073a-47ea-816f-4c329264a828"
AUTHORIZE_URL = "https://auth.x.ai/oauth2/authorize"
TOKEN_URL = "https://auth.x.ai/oauth2/token"
REDIRECT_URI = "http://127.0.0.1:56121/callback"
SCOPE = "openid profile email offline_access grok-cli:access api:access"
CALLBACK_PORT = 56121


class OAuthError(Exception):
    pass


def random_url_safe(n: int = 64) -> str:
    return secrets.token_urlsafe(n)[:n]


def code_challenge_s256(verifier: str) -> str:
    digest = hashlib.sha256(verifier.encode("utf-8")).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


def parse_callback_path(path: str) -> tuple[str, str] | None:
    """Parse `/callback?code=…&state=…` from an HTTP request path."""
    if "/callback" not in path:
        return None
    parsed = urllib.parse.urlparse(path)
    qs = urllib.parse.parse_qs(parsed.query)
    code = (qs.get("code") or [""])[0]
    state = (qs.get("state") or [""])[0]
    if not code or not state:
        return None
    return code, state


def parse_callback_request(request: str) -> tuple[str, str] | None:
    first = request.splitlines()[0] if request else ""
    parts = first.split(" ")
    if len(parts) < 2:
        return None
    return parse_callback_path(parts[1])


@dataclass
class _CallbackResult:
    code: str | None = None
    state: str | None = None
    error: str | None = None


def _make_handler(result: _CallbackResult, done: threading.Event):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args) -> None:  # noqa: A003
            return

        def do_GET(self) -> None:  # noqa: N802
            parsed = parse_callback_path(self.path)
            if parsed is None:
                self.send_response(400)
                self.end_headers()
                self.wfile.write(b"Missing code/state")
                result.error = "missing"
                done.set()
                return
            result.code, result.state = parsed
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b"<html><body><h1>Signed in</h1>"
                b"<p>You can close this window and return to SuperGrok for Zed.</p>"
                b"</body></html>"
            )
            done.set()

    return Handler


def exchange_code(code: str, verifier: str) -> OAuthTokens:
    body = urllib.parse.urlencode(
        {
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": REDIRECT_URI,
            "client_id": CLIENT_ID,
            "code_verifier": verifier,
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        TOKEN_URL,
        data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            payload = resp.read().decode("utf-8")
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")[:200]
        raise OAuthError(f"Token exchange failed: {detail}") from exc
    except urllib.error.URLError as exc:
        raise OAuthError(f"Token exchange failed: {exc}") from exc

    import json

    data = json.loads(payload)
    access = data.get("access_token")
    if not access:
        raise OAuthError("Invalid OAuth response from xAI.")
    refresh = data.get("refresh_token") or ""
    expires_in = float(data.get("expires_in") or 3600)
    return OAuthTokens(
        access_token=str(access),
        refresh_token=str(refresh),
        expires_at=time.time() + expires_in,
    )


def sign_in(
    *,
    timeout: float = 180.0,
    open_browser: Callable[[str], None] | None = None,
) -> OAuthTokens:
    verifier = random_url_safe(64)
    challenge = code_challenge_s256(verifier)
    state = random_url_safe(32)

    result = _CallbackResult()
    done = threading.Event()
    try:
        server = HTTPServer(("127.0.0.1", CALLBACK_PORT), _make_handler(result, done))
    except OSError as exc:
        raise OAuthError(
            "Port 56121 is in use. Close the other app using it, then try again."
        ) from exc

    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    query = urllib.parse.urlencode(
        {
            "response_type": "code",
            "client_id": CLIENT_ID,
            "redirect_uri": REDIRECT_URI,
            "scope": SCOPE,
            "state": state,
            "code_challenge": challenge,
            "code_challenge_method": "S256",
            "plan": "generic",
            "referrer": "supergrok-zed",
        }
    )
    auth_url = f"{AUTHORIZE_URL}?{query}"
    opener = open_browser or webbrowser.open
    opener(auth_url)

    try:
        if not done.wait(timeout):
            raise OAuthError("Sign-in timed out. Try again.")
        if result.error or not result.code or not result.state:
            raise OAuthError("No authorization code received.")
        if result.state != state:
            raise OAuthError("OAuth state mismatch. Try signing in again.")
        return exchange_code(result.code, verifier)
    finally:
        server.shutdown()
        server.server_close()
