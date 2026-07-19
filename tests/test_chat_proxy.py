import asyncio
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


@respx.mock
async def test_chat_stream(app_settings):
    sse = (
        b'data: {"id":"1","choices":[{"delta":{"content":"he"}}]}\n\n'
        b'data: {"id":"1","choices":[{"delta":{"content":"llo"}}]}\n\n'
        b"data: [DONE]\n\n"
    )
    respx.post("https://api.x.ai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            content=sse,
            headers={"content-type": "text/event-stream"},
        )
    )
    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        async with client.stream(
            "POST",
            "/v1/chat/completions",
            json={
                "model": "supergrok",
                "messages": [{"role": "user", "content": "hi"}],
                "stream": True,
            },
        ) as r:
            assert r.status_code == 200
            body = await r.aread()
    assert b"he" in body
    assert b"[DONE]" in body


async def test_stream_client_stays_open_for_delayed_chunks(app_settings, monkeypatch):
    """Multi-chunk delayed upstream stream fails if AsyncClient closes before body drain.

    Buffered respx content= mocks hide early client close; this transport yields
    chunks over time and asserts aiter runs only while the client is still open.
    """
    chunks = [
        b'data: {"id":"1","choices":[{"delta":{"content":"he"}}]}\n\n',
        b'data: {"id":"1","choices":[{"delta":{"content":"llo"}}]}\n\n',
        b"data: [DONE]\n\n",
    ]
    events: list[str] = []

    class DelayedStream(httpx.AsyncByteStream):
        def __init__(self, parts: list[bytes]):
            self._parts = parts

        async def __aiter__(self):
            for i, part in enumerate(self._parts):
                events.append(f"yield_{i}")
                yield part
                if i + 1 < len(self._parts):
                    await asyncio.sleep(0.05)

        async def aclose(self) -> None:
            events.append("stream_aclose")

    class DelayedTransport(httpx.AsyncBaseTransport):
        async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                headers={"content-type": "text/event-stream"},
                stream=DelayedStream(chunks),
            )

    real_init = httpx.AsyncClient.__init__

    def proxy_client_init(self, *args, **kwargs):
        # Inject delayed multi-chunk transport for the proxy upstream client only
        # (test harness uses ASGITransport against the FastAPI app).
        if not isinstance(kwargs.get("transport"), ASGITransport):
            kwargs["transport"] = DelayedTransport()
        real_init(self, *args, **kwargs)

    real_aclose = httpx.AsyncClient.aclose

    async def tracking_aclose(self):
        events.append("client_aclose")
        return await real_aclose(self)

    monkeypatch.setattr(httpx.AsyncClient, "__init__", proxy_client_init)
    monkeypatch.setattr(httpx.AsyncClient, "aclose", tracking_aclose)

    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        async with client.stream(
            "POST",
            "/v1/chat/completions",
            json={
                "model": "supergrok",
                "messages": [{"role": "user", "content": "hi"}],
                "stream": True,
            },
        ) as r:
            assert r.status_code == 200
            body = await r.aread()

    assert b"he" in body
    assert b"llo" in body
    assert b"[DONE]" in body
    # All upstream chunks must be yielded before the upstream client is closed
    yield_idxs = [i for i, e in enumerate(events) if e.startswith("yield_")]
    aclose_idxs = [i for i, e in enumerate(events) if e == "client_aclose"]
    assert yield_idxs, f"expected chunk yields, events={events}"
    assert aclose_idxs, f"expected client aclose, events={events}"
    assert max(yield_idxs) < min(aclose_idxs), (
        f"client closed before stream finished: events={events}"
    )


@respx.mock
async def test_retry_429_then_success(app_settings):
    app_settings.max_retries = 2
    route = respx.post("https://api.x.ai/v1/chat/completions")
    route.side_effect = [
        httpx.Response(429, json={"error": {"message": "rate limit"}}),
        httpx.Response(
            200,
            json={"id": "ok", "choices": [{"message": {"role": "assistant", "content": "done"}}]},
        ),
    ]
    app = create_app(app_settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.post(
            "/v1/chat/completions",
            json={"model": "supergrok", "messages": [{"role": "user", "content": "hi"}]},
        )
    assert r.status_code == 200
    assert r.json()["choices"][0]["message"]["content"] == "done"
    assert route.call_count == 2
