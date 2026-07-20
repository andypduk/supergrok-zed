from __future__ import annotations

import asyncio
import logging
import random
import time
from typing import Any

import httpx
from fastapi.responses import JSONResponse, Response, StreamingResponse

from supergrok_zed.config import AUTH_MODE_OAUTH, Settings
from supergrok_zed.models import resolve_model
from supergrok_zed.oauth import (
    access_token_needs_refresh,
    clear_oauth_env_tokens,
    refresh_access_token,
)

log = logging.getLogger("supergrok_zed.proxy")

RETRYABLE_STATUS = {429, 502, 503, 504}

_refresh_lock = asyncio.Lock()


def auth_error_response(message: str) -> JSONResponse:
    return JSONResponse(
        status_code=401,
        content={
            "error": {
                "message": message,
                "type": "auth_error",
            }
        },
    )


async def _backoff_sleep(attempt: int) -> None:
    # attempt is 0-based after a failure
    base = 0.5 * (2**attempt)
    delay = min(base, 8.0) * (0.5 + random.random())
    await asyncio.sleep(delay)


async def ensure_bearer(settings: Settings) -> str | None:
    """Return a usable Bearer secret, refreshing OAuth tokens when needed."""
    if settings.auth_mode != AUTH_MODE_OAUTH:
        return settings.api_key

    if settings.access_token and not access_token_needs_refresh(settings):
        return settings.access_token

    if not settings.refresh_token:
        return settings.access_token

    async with _refresh_lock:
        # Re-check after waiting for another refresh.
        if settings.access_token and not access_token_needs_refresh(settings):
            return settings.access_token
        try:
            await refresh_access_token(settings)
        except Exception as exc:
            log.warning("event=oauth_refresh_error error=%s", exc)
            if settings.env_file_path is not None and not settings.access_token:
                try:
                    clear_oauth_env_tokens(settings.env_file_path)
                except OSError:
                    pass
            if not settings.access_token:
                return None
    return settings.access_token


async def _refresh_after_401(settings: Settings) -> bool:
    if settings.auth_mode != AUTH_MODE_OAUTH or not settings.refresh_token:
        return False
    async with _refresh_lock:
        try:
            await refresh_access_token(settings)
            return True
        except Exception as exc:
            log.warning("event=oauth_refresh_on_401_failed error=%s", exc)
            if settings.env_file_path is not None:
                try:
                    clear_oauth_env_tokens(settings.env_file_path)
                except OSError:
                    pass
            settings.access_token = None
            settings.refresh_token = None
            return False


async def proxy_chat_completions(settings: Settings, body: dict[str, Any]) -> Response:
    token = await ensure_bearer(settings)
    if not token:
        return auth_error_response(settings.missing_auth_message())

    model_in, model_out = resolve_model(body.get("model"), settings)
    forward = dict(body)
    forward["model"] = model_out
    stream = bool(forward.get("stream"))

    url = f"{settings.upstream}/chat/completions"
    timeout = httpx.Timeout(
        settings.request_timeout_s,
        connect=settings.connect_timeout_s,
    )

    started = time.perf_counter()
    max_rate_retries = max(0, settings.max_retries)
    rate_failures = 0
    last_exc: Exception | None = None
    did_auth_retry = False

    # Keep AsyncClient open until the StreamingResponse body is fully consumed.
    # Closing in `async with` before ASGI drains the generator breaks multi-chunk SSE.
    client = httpx.AsyncClient(timeout=timeout)
    stream_handed_off = False
    try:
        while True:
            headers = {
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
            }
            try:
                if stream:
                    req = client.build_request("POST", url, json=forward, headers=headers)
                    upstream = await client.send(req, stream=True)
                    if (
                        upstream.status_code == 401
                        and not did_auth_retry
                        and settings.auth_mode == AUTH_MODE_OAUTH
                    ):
                        await upstream.aclose()
                        if await _refresh_after_401(settings) and settings.access_token:
                            token = settings.access_token
                            did_auth_retry = True
                            continue
                        return auth_error_response(
                            "OAuth session expired — sign in again in SuperGrok for Zed"
                        )

                    if (
                        upstream.status_code in RETRYABLE_STATUS
                        and rate_failures < max_rate_retries
                    ):
                        await upstream.aclose()
                        await _backoff_sleep(rate_failures)
                        rate_failures += 1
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
                if (
                    upstream.status_code == 401
                    and not did_auth_retry
                    and settings.auth_mode == AUTH_MODE_OAUTH
                ):
                    if await _refresh_after_401(settings) and settings.access_token:
                        token = settings.access_token
                        did_auth_retry = True
                        continue
                    return auth_error_response(
                        "OAuth session expired — sign in again in SuperGrok for Zed"
                    )

                if (
                    upstream.status_code in RETRYABLE_STATUS
                    and rate_failures < max_rate_retries
                ):
                    await _backoff_sleep(rate_failures)
                    rate_failures += 1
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
                if rate_failures >= max_rate_retries:
                    break
                await _backoff_sleep(rate_failures)
                rate_failures += 1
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
