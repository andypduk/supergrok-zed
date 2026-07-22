"""OAuth token refresh for SuperGrok / X Premium subscription auth."""

from __future__ import annotations

import logging
import time
from pathlib import Path
from typing import Any

import httpx

from supergrok_zed.config import Settings, default_env_file_path
from supergrok_zed.paths import harden_private_file

log = logging.getLogger("supergrok_zed.oauth")

# Public xAI CLI / agent client (same as Hermes / grok-oauth-mcp).
XAI_OAUTH_CLIENT_ID = "b1a00492-073a-47ea-816f-4c329264a828"
XAI_TOKEN_URL = "https://auth.x.ai/oauth2/token"
REFRESH_SKEW_S = 60.0


def _bash_single_quote(value: str) -> str:
    return "'" + value.replace("'", "'\\''") + "'"


def write_oauth_env_file(
    path: Path,
    *,
    access_token: str,
    refresh_token: str,
    expires_at: float,
) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    body = (
        f"XAI_ACCESS_TOKEN={_bash_single_quote(access_token)}\n"
        f"XAI_REFRESH_TOKEN={_bash_single_quote(refresh_token)}\n"
        f"XAI_TOKEN_EXPIRES_AT={_bash_single_quote(str(int(expires_at)))}\n"
    )
    path.write_text(body, encoding="utf-8")
    harden_private_file(path)


def write_api_key_env_file(path: Path, api_key: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    body = f"XAI_API_KEY={_bash_single_quote(api_key)}\n"
    path.write_text(body, encoding="utf-8")
    harden_private_file(path)


def access_token_needs_refresh(settings: Settings, *, now: float | None = None) -> bool:
    if not settings.access_token:
        return True
    if settings.token_expires_at is None:
        return False
    t = time.time() if now is None else now
    return t >= (settings.token_expires_at - REFRESH_SKEW_S)


async def refresh_access_token(
    settings: Settings,
    *,
    client: httpx.AsyncClient | None = None,
    env_path: Path | None = None,
) -> Settings:
    """Refresh OAuth tokens; update settings in place and persist env file.

    Raises httpx.HTTPError or ValueError on failure.
    """
    if not settings.refresh_token:
        raise ValueError("XAI_REFRESH_TOKEN is not set")

    own_client = client is None
    if client is None:
        client = httpx.AsyncClient(timeout=httpx.Timeout(30.0, connect=10.0))

    try:
        resp = await client.post(
            XAI_TOKEN_URL,
            data={
                "grant_type": "refresh_token",
                "refresh_token": settings.refresh_token,
                "client_id": XAI_OAUTH_CLIENT_ID,
            },
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        if resp.status_code >= 400:
            log.warning(
                "event=oauth_refresh_failed status=%s body=%s",
                resp.status_code,
                resp.text[:200],
            )
            resp.raise_for_status()

        data: dict[str, Any] = resp.json()
        access = data.get("access_token")
        if not access or not isinstance(access, str):
            raise ValueError("token response missing access_token")

        refresh = data.get("refresh_token")
        if isinstance(refresh, str) and refresh.strip():
            settings.refresh_token = refresh.strip()
        settings.access_token = access.strip()

        expires_in = data.get("expires_in")
        if expires_in is not None:
            settings.token_expires_at = time.time() + float(expires_in)
        else:
            settings.token_expires_at = time.time() + 3600.0

        out = env_path
        if out is None:
            out = settings.env_file_path or default_env_file_path()
        write_oauth_env_file(
            out,
            access_token=settings.access_token,
            refresh_token=settings.refresh_token or "",
            expires_at=settings.token_expires_at,
        )
        log.info("event=oauth_refresh_ok expires_at=%s", int(settings.token_expires_at))
        return settings
    finally:
        if own_client:
            await client.aclose()


def clear_oauth_env_tokens(path: Path) -> None:
    """Overwrite env so oauth mode has no usable tokens (keep file present)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "# oauth session invalid — sign in again in SuperGrok for Zed\n",
        encoding="utf-8",
    )
    harden_private_file(path)
