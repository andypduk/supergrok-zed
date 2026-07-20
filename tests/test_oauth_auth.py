import json
import time

import httpx
import pytest
import respx
from httpx import ASGITransport, AsyncClient

from supergrok_zed.app import create_app
from supergrok_zed.config import AUTH_MODE_API_KEY, AUTH_MODE_OAUTH, load_settings, Settings
from supergrok_zed.oauth import (
    XAI_TOKEN_URL,
    access_token_needs_refresh,
    refresh_access_token,
    write_oauth_env_file,
)


def test_load_auth_mode_oauth_from_toml(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text('auth_mode = "oauth"\n', encoding="utf-8")
    s = load_settings(
        config_path=cfg,
        environ={
            "XAI_ACCESS_TOKEN": "at",
            "XAI_REFRESH_TOKEN": "rt",
            "XAI_TOKEN_EXPIRES_AT": str(int(time.time()) + 3600),
            "XAI_API_KEY": "should-be-ignored",
        },
    )
    assert s.auth_mode == AUTH_MODE_OAUTH
    assert s.access_token == "at"
    assert s.refresh_token == "rt"
    assert s.api_key is None


def test_load_api_key_mode_ignores_oauth_env(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text('auth_mode = "api_key"\n', encoding="utf-8")
    s = load_settings(
        config_path=cfg,
        environ={
            "XAI_API_KEY": "key",
            "XAI_ACCESS_TOKEN": "at",
            "XAI_REFRESH_TOKEN": "rt",
        },
    )
    assert s.auth_mode == AUTH_MODE_API_KEY
    assert s.api_key == "key"
    assert s.access_token is None


def test_default_auth_mode_api_key(tmp_path):
    s = load_settings(config_path=tmp_path / "missing.toml", environ={})
    assert s.auth_mode == AUTH_MODE_API_KEY


def test_access_token_needs_refresh_skew():
    now = 1_000_000.0
    s = Settings(
        auth_mode=AUTH_MODE_OAUTH,
        access_token="a",
        token_expires_at=now + 30,
    )
    assert access_token_needs_refresh(s, now=now) is True
    s.token_expires_at = now + 120
    assert access_token_needs_refresh(s, now=now) is False


@respx.mock
async def test_refresh_access_token_updates_env(tmp_path):
    env_path = tmp_path / "env"
    write_oauth_env_file(
        env_path,
        access_token="old",
        refresh_token="old-rt",
        expires_at=time.time() - 10,
    )
    respx.post(XAI_TOKEN_URL).mock(
        return_value=httpx.Response(
            200,
            json={
                "access_token": "new-at",
                "refresh_token": "new-rt",
                "expires_in": 3600,
                "token_type": "Bearer",
            },
        )
    )
    s = Settings(
        auth_mode=AUTH_MODE_OAUTH,
        access_token="old",
        refresh_token="old-rt",
        token_expires_at=time.time() - 10,
        env_file_path=env_path,
    )
    await refresh_access_token(s, env_path=env_path)
    assert s.access_token == "new-at"
    assert s.refresh_token == "new-rt"
    text = env_path.read_text(encoding="utf-8")
    assert "new-at" in text
    assert "new-rt" in text


async def test_missing_oauth_token_returns_401():
    settings = Settings(auth_mode=AUTH_MODE_OAUTH, access_token=None, upstream="https://api.x.ai/v1")
    app = create_app(settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"model": "supergrok", "messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 401
    body = r.json()
    assert body["error"]["type"] == "auth_error"
    assert "XAI_ACCESS_TOKEN" in body["error"]["message"]


@respx.mock
async def test_oauth_bearer_used_for_chat():
    route = respx.post("https://api.x.ai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "id": "1",
                "choices": [{"message": {"role": "assistant", "content": "ok"}}],
            },
        )
    )
    settings = Settings(
        auth_mode=AUTH_MODE_OAUTH,
        access_token="oauth-token",
        refresh_token="rt",
        token_expires_at=time.time() + 3600,
        upstream="https://api.x.ai/v1",
        aliases={"supergrok": "grok-4.5"},
        default_model="grok-4.5",
    )
    app = create_app(settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"model": "supergrok", "messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 200
    assert route.calls.last.request.headers["Authorization"] == "Bearer oauth-token"


@respx.mock
async def test_oauth_401_refreshes_and_retries(tmp_path):
    env_path = tmp_path / "env"
    write_oauth_env_file(
        env_path,
        access_token="stale",
        refresh_token="rt",
        expires_at=time.time() + 3600,
    )
    chat = respx.post("https://api.x.ai/v1/chat/completions")
    chat.side_effect = [
        httpx.Response(401, json={"error": {"message": "expired"}}),
        httpx.Response(
            200,
            json={"id": "ok", "choices": [{"message": {"role": "assistant", "content": "done"}}]},
        ),
    ]
    respx.post(XAI_TOKEN_URL).mock(
        return_value=httpx.Response(
            200,
            json={
                "access_token": "fresh",
                "refresh_token": "rt2",
                "expires_in": 3600,
            },
        )
    )
    settings = Settings(
        auth_mode=AUTH_MODE_OAUTH,
        access_token="stale",
        refresh_token="rt",
        token_expires_at=time.time() + 3600,
        env_file_path=env_path,
        upstream="https://api.x.ai/v1",
        aliases={"supergrok": "grok-4.5"},
        default_model="grok-4.5",
        max_retries=0,
    )
    app = create_app(settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"model": "supergrok", "messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 200
    assert chat.call_count == 2
    assert chat.calls.last.request.headers["Authorization"] == "Bearer fresh"
    assert settings.access_token == "fresh"


@respx.mock
async def test_oauth_refresh_fail_no_loop(tmp_path):
    env_path = tmp_path / "env"
    write_oauth_env_file(
        env_path,
        access_token="stale",
        refresh_token="bad-rt",
        expires_at=time.time() + 3600,
    )
    chat = respx.post("https://api.x.ai/v1/chat/completions").mock(
        return_value=httpx.Response(401, json={"error": {"message": "expired"}}),
    )
    respx.post(XAI_TOKEN_URL).mock(
        return_value=httpx.Response(400, json={"error": "invalid_grant"}),
    )
    settings = Settings(
        auth_mode=AUTH_MODE_OAUTH,
        access_token="stale",
        refresh_token="bad-rt",
        token_expires_at=time.time() + 3600,
        env_file_path=env_path,
        upstream="https://api.x.ai/v1",
        aliases={"supergrok": "grok-4.5"},
        default_model="grok-4.5",
        max_retries=2,
    )
    app = create_app(settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"model": "supergrok", "messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 401
    assert r.json()["error"]["type"] == "auth_error"
    assert chat.call_count == 1
