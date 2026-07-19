import json

import httpx
import pytest
import respx
from httpx import ASGITransport, AsyncClient

from supergrok_zed.app import create_app
from supergrok_zed.config import Settings


@pytest.fixture
def app_settings():
    return Settings(
        api_key="test-key",
        upstream="https://api.x.ai/v1",
        aliases={"supergrok": "grok-4.5"},
        default_model="grok-4.5",
        max_retries=2,
    )


async def test_missing_api_key_returns_401():
    settings = Settings(api_key=None, upstream="https://api.x.ai/v1")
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
    assert "XAI_API_KEY" in body["error"]["message"]


@respx.mock
async def test_chat_non_stream_proxies_and_resolves_alias(app_settings):
    route = respx.post("https://api.x.ai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "id": "chatcmpl-1",
                "object": "chat.completion",
                "choices": [
                    {
                        "index": 0,
                        "message": {"role": "assistant", "content": "hello"},
                        "finish_reason": "stop",
                    }
                ],
                "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
            },
        )
    )
    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={
                "model": "supergrok",
                "messages": [{"role": "user", "content": "hi"}],
                "stream": False,
            },
        )
    assert r.status_code == 200
    assert r.json()["choices"][0]["message"]["content"] == "hello"
    assert route.called
    sent = json.loads(route.calls.last.request.content.decode())
    assert sent["model"] == "grok-4.5"
    assert route.calls.last.request.headers["Authorization"] == "Bearer test-key"


@respx.mock
async def test_default_model_when_missing(app_settings):
    route = respx.post("https://api.x.ai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={"id": "x", "choices": [{"message": {"role": "assistant", "content": "ok"}}]},
        )
    )
    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 200
    sent = json.loads(route.calls.last.request.content.decode())
    assert sent["model"] == "grok-4.5"


async def test_invalid_json_body(app_settings):
    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            content=b"not-json",
            headers={"content-type": "application/json"},
        )
    assert r.status_code == 400
