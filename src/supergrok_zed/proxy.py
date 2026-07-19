from __future__ import annotations

import asyncio
import logging
import random
import time
from typing import Any

import httpx
from fastapi.responses import JSONResponse, Response, StreamingResponse

from supergrok_zed.config import Settings
from supergrok_zed.models import resolve_model

log = logging.getLogger("supergrok_zed.proxy")

RETRYABLE_STATUS = {429, 502, 503, 504}


def auth_error_response() -> JSONResponse:
    return JSONResponse(
        status_code=401,
        content={
            "error": {
                "message": "XAI_API_KEY is not set",
                "type": "auth_error",
            }
        },
    )


async def _backoff_sleep(attempt: int) -> None:
    # attempt is 0-based after a failure
    base = 0.5 * (2**attempt)
    delay = min(base, 8.0) * (0.5 + random.random())
    await asyncio.sleep(delay)


async def proxy_chat_completions(settings: Settings, body: dict[str, Any]) -> Response:
    if not settings.api_key:
        return auth_error_response()

    model_in, model_out = resolve_model(body.get("model"), settings)
    forward = dict(body)
    forward["model"] = model_out
    stream = bool(forward.get("stream"))

    url = f"{settings.upstream}/chat/completions"
    headers = {
        "Authorization": f"Bearer {settings.api_key}",
        "Content-Type": "application/json",
    }
    timeout = httpx.Timeout(
        settings.request_timeout_s,
        connect=settings.connect_timeout_s,
    )

    started = time.perf_counter()
    total_attempts = 1 + max(0, settings.max_retries)
    last_exc: Exception | None = None

    # Keep AsyncClient open until the StreamingResponse body is fully consumed.
    # Closing in `async with` before ASGI drains the generator breaks multi-chunk SSE.
    client = httpx.AsyncClient(timeout=timeout)
    stream_handed_off = False
    try:
        for attempt in range(total_attempts):
            try:
                if stream:
                    req = client.build_request("POST", url, json=forward, headers=headers)
                    upstream = await client.send(req, stream=True)
                    if upstream.status_code in RETRYABLE_STATUS and attempt + 1 < total_attempts:
                        await upstream.aclose()
                        await _backoff_sleep(attempt)
                        continue

                    async def byte_iter():
                        try:
                            async for chunk in upstream.aiter_raw():
                                yield chunk
                        finally:
                            # Always close client even if upstream.aclose raises.
                            try:
                                await upstream.aclose()
                            finally:
                                await client.aclose()
                                latency_ms = int((time.perf_counter() - started) * 1000)
                                log.info(
                                    "event=chat_completion method=POST path=/v1/chat/completions "
                                    "model_in=%s model_out=%s status=%s latency_ms=%s stream=true",
                                    model_in or "(default)",
                                    model_out,
                                    upstream.status_code,
                                    latency_ms,
                                )

                    stream_handed_off = True
                    return StreamingResponse(
                        byte_iter(),
                        status_code=upstream.status_code,
                        media_type=upstream.headers.get("content-type", "text/event-stream"),
                    )

                # non-stream: body is fully read into memory before return
                upstream = await client.post(url, json=forward, headers=headers)
                if upstream.status_code in RETRYABLE_STATUS and attempt + 1 < total_attempts:
                    await _backoff_sleep(attempt)
                    continue

                latency_ms = int((time.perf_counter() - started) * 1000)
                usage = ""
                try:
                    data = upstream.json()
                    if isinstance(data, dict) and "usage" in data:
                        usage = str(data.get("usage"))
                except Exception:
                    data = None

                log.info(
                    "event=chat_completion method=POST path=/v1/chat/completions "
                    "model_in=%s model_out=%s status=%s latency_ms=%s stream=false usage=%s",
                    model_in or "(default)",
                    model_out,
                    upstream.status_code,
                    latency_ms,
                    usage,
                )

                return Response(
                    content=upstream.content,
                    status_code=upstream.status_code,
                    media_type=upstream.headers.get("content-type", "application/json"),
                )
            except (httpx.ConnectError, httpx.TimeoutException, httpx.NetworkError) as exc:
                last_exc = exc
                if attempt + 1 >= total_attempts:
                    break
                await _backoff_sleep(attempt)
    finally:
        if not stream_handed_off:
            await client.aclose()

    log.error(
        "event=chat_completion_failed model_in=%s model_out=%s error=%s",
        model_in or "(default)",
        model_out,
        last_exc,
    )
    return JSONResponse(
        status_code=502,
        content={
            "error": {
                "message": f"Upstream request failed: {last_exc}",
                "type": "upstream_error",
            }
        },
    )
