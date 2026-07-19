# SuperGrok Zed Connector Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a local OpenAI-compatible FastAPI proxy that Zed can call on `127.0.0.1:8787`, authenticating to xAI with `XAI_API_KEY`, with model aliases, defaults, streaming, retries, CLI, and optional LaunchAgent.

**Architecture:** Explicit OpenAI-shaped routes (`/healthz`, `/v1/models`, `/v1/chat/completions`) that resolve aliases, inject the server-side API key, and stream-proxy to `https://api.x.ai/v1` via async httpx. Config from `~/.config/supergrok-zed/config.toml` with env overrides. CLI entrypoint `supergrok-zed` for serve / init-config / install-launchagent / uninstall-launchagent.

**Tech Stack:** Python 3.12+, FastAPI, uvicorn, httpx, pydantic (via FastAPI), tomllib, pytest, pytest-asyncio, respx, httpx ASGI transport, uv packaging.

**Spec:** `docs/superpowers/specs/2026-07-19-supergrok-zed-connector-design.md`

## Global Constraints

- Python 3.12+; package name `supergrok-zed`; import package `supergrok_zed` under `src/`
- Upstream default `https://api.x.ai/v1`; never store `XAI_API_KEY` in config.toml
- Default bind `127.0.0.1:8787`; refuse `0.0.0.0` unless `SUPERGROK_ZED_ALLOW_REMOTE=1`
- Client Authorization headers ignored; only env `XAI_API_KEY` used upstream
- Retries: total attempts = `1 + max_retries`; only before any response body is sent; on connect errors, pre-header timeouts, 429, 502, 503, 504
- `log_prompts` default false — never log API keys; do not log message content when false
- All automated tests offline with mocked upstream
- Project root: `/Users/andy/Development/supergrok-zed`

## File map

| Path | Responsibility |
|------|----------------|
| `pyproject.toml` | Package metadata, deps, entrypoint, pytest config |
| `src/supergrok_zed/__init__.py` | Version string |
| `src/supergrok_zed/config.py` | Settings dataclass + load from toml/env |
| `src/supergrok_zed/logging_setup.py` | Configure stdlib logging |
| `src/supergrok_zed/models.py` | Alias resolve + `/v1/models` catalog |
| `src/supergrok_zed/proxy.py` | Upstream httpx client, chat proxy, stream, retries |
| `src/supergrok_zed/app.py` | FastAPI app and routes |
| `src/supergrok_zed/cli.py` | CLI commands |
| `launchd/com.supergrok.zed.connector.plist.template` | LaunchAgent template |
| `tests/conftest.py` | Shared fixtures (settings, ASGI client) |
| `tests/test_*.py` | Unit/integration tests |
| `README.md` | Install, run, Zed wiring, LaunchAgent |

---

### Task 1: Package skeleton and health endpoint

**Files:**
- Create: `pyproject.toml`
- Create: `src/supergrok_zed/__init__.py`
- Create: `src/supergrok_zed/config.py`
- Create: `src/supergrok_zed/logging_setup.py`
- Create: `src/supergrok_zed/app.py`
- Create: `tests/conftest.py`
- Create: `tests/test_health.py`
- Create: `tests/test_config.py`
- Modify: `.gitignore` (ensure `.venv/`, `uv.lock` optional keep)

**Interfaces:**
- Consumes: nothing prior
- Produces: `Settings` dataclass; `load_settings(config_path: Path | None = None, environ: Mapping[str, str] | None = None) -> Settings`; `create_app(settings: Settings | None = None) -> FastAPI`; `configure_logging(level: str) -> None`

- [ ] **Step 1: Create `pyproject.toml`**

```toml
[project]
name = "supergrok-zed"
version = "0.1.0"
description = "Local OpenAI-compatible SuperGrok/xAI connector for Zed"
readme = "README.md"
requires-python = ">=3.12"
dependencies = [
  "fastapi>=0.115.0",
  "uvicorn[standard]>=0.32.0",
  "httpx>=0.27.0",
]

[project.optional-dependencies]
dev = [
  "pytest>=8.0",
  "pytest-asyncio>=0.24.0",
  "respx>=0.21.0",
]

[project.scripts]
supergrok-zed = "supergrok_zed.cli:main"

[build-system]
requires = ["hatchling"]
build-backend = "hatchling.build"

[tool.hatch.build.targets.wheel]
packages = ["src/supergrok_zed"]

[tool.pytest.ini_options]
asyncio_mode = "auto"
asyncio_default_fixture_loop_scope = "function"
testpaths = ["tests"]
pythonpath = ["src"]
```

- [ ] **Step 2: Write failing config + health tests**

`tests/test_config.py`:

```python
import os
from pathlib import Path

from supergrok_zed.config import load_settings, Settings


def test_defaults_without_file(tmp_path, monkeypatch):
    monkeypatch.delenv("SUPERGROK_ZED_PORT", raising=False)
    monkeypatch.delenv("SUPERGROK_ZED_HOST", raising=False)
    monkeypatch.delenv("XAI_API_KEY", raising=False)
    s = load_settings(config_path=tmp_path / "missing.toml", environ={})
    assert s.host == "127.0.0.1"
    assert s.port == 8787
    assert s.default_model == "grok-4.5"
    assert s.upstream == "https://api.x.ai/v1"
    assert s.max_retries == 2
    assert s.api_key is None
    assert s.aliases["supergrok"] == "grok-4.5"


def test_config_env_override(tmp_path, monkeypatch):
    cfg = tmp_path / "config.toml"
    cfg.write_text(
        'host = "127.0.0.1"\nport = 8787\ndefault_model = "grok-4.5"\n',
        encoding="utf-8",
    )
    environ = {
        "SUPERGROK_ZED_PORT": "9999",
        "SUPERGROK_ZED_DEFAULT_MODEL": "grok-custom",
        "XAI_API_KEY": "test-key",
    }
    s = load_settings(config_path=cfg, environ=environ)
    assert s.port == 9999
    assert s.default_model == "grok-custom"
    assert s.api_key == "test-key"


def test_toml_aliases(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text(
        'default_model = "grok-4.5"\n\n[aliases]\nsupergrok = "grok-4.5"\nfast = "grok-fast"\n',
        encoding="utf-8",
    )
    s = load_settings(config_path=cfg, environ={})
    assert s.aliases["fast"] == "grok-fast"
```

`tests/test_health.py`:

```python
from httpx import ASGITransport, AsyncClient

from supergrok_zed.app import create_app
from supergrok_zed.config import Settings


async def test_healthz():
    settings = Settings()
    app = create_app(settings)
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.get("/healthz")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}
```

- [ ] **Step 3: Run tests to verify they fail**

Run:

```bash
cd /Users/andy/Development/supergrok-zed
uv venv .venv
source .venv/bin/activate
uv pip install -e ".[dev]"
pytest tests/test_config.py tests/test_health.py -v
```

Expected: FAIL (module/import not found or missing symbols)

- [ ] **Step 4: Implement config, logging, minimal app**

`src/supergrok_zed/__init__.py`:

```python
__version__ = "0.1.0"
```

`src/supergrok_zed/config.py`:

```python
from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Mapping

DEFAULT_ALIASES: dict[str, str] = {
    "supergrok": "grok-4.5",
    "grok": "grok-4.5",
}

KNOWN_MODELS: tuple[str, ...] = (
    "grok-4.5",
    "grok-4.3",
    "grok-4-1-fast-reasoning",
    "grok-4-1-fast-non-reasoning",
)


def default_config_path() -> Path:
    return Path.home() / ".config" / "supergrok-zed" / "config.toml"


def default_env_file_path() -> Path:
    return Path.home() / ".config" / "supergrok-zed" / "env"


@dataclass
class Settings:
    host: str = "127.0.0.1"
    port: int = 8787
    default_model: str = "grok-4.5"
    upstream: str = "https://api.x.ai/v1"
    request_timeout_s: float = 600.0
    connect_timeout_s: float = 10.0
    max_retries: int = 2
    log_level: str = "info"
    log_prompts: bool = False
    aliases: dict[str, str] = field(default_factory=lambda: dict(DEFAULT_ALIASES))
    api_key: str | None = None
    allow_remote: bool = False


def _parse_bool(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes", "on"}


def load_settings(
    config_path: Path | None = None,
    environ: Mapping[str, str] | None = None,
) -> Settings:
    env = dict(os.environ if environ is None else environ)
    path = config_path
    if path is None:
        override = env.get("SUPERGROK_ZED_CONFIG")
        path = Path(override) if override else default_config_path()

    data: dict = {}
    if path.is_file():
        with path.open("rb") as f:
            data = tomllib.load(f)

    aliases = dict(DEFAULT_ALIASES)
    file_aliases = data.get("aliases") or {}
    if isinstance(file_aliases, dict):
        aliases.update({str(k): str(v) for k, v in file_aliases.items()})

    settings = Settings(
        host=str(data.get("host", "127.0.0.1")),
        port=int(data.get("port", 8787)),
        default_model=str(data.get("default_model", "grok-4.5")),
        upstream=str(data.get("upstream", "https://api.x.ai/v1")).rstrip("/"),
        request_timeout_s=float(data.get("request_timeout_s", 600)),
        connect_timeout_s=float(data.get("connect_timeout_s", 10)),
        max_retries=int(data.get("max_retries", 2)),
        log_level=str(data.get("log_level", "info")),
        log_prompts=bool(data.get("log_prompts", False)),
        aliases=aliases,
        api_key=None,
        allow_remote=False,
    )

    if "SUPERGROK_ZED_HOST" in env:
        settings.host = env["SUPERGROK_ZED_HOST"]
    if "SUPERGROK_ZED_PORT" in env:
        settings.port = int(env["SUPERGROK_ZED_PORT"])
    if "SUPERGROK_ZED_DEFAULT_MODEL" in env:
        settings.default_model = env["SUPERGROK_ZED_DEFAULT_MODEL"]
    if "SUPERGROK_ZED_UPSTREAM" in env:
        settings.upstream = env["SUPERGROK_ZED_UPSTREAM"].rstrip("/")
    if "SUPERGROK_ZED_LOG_LEVEL" in env:
        settings.log_level = env["SUPERGROK_ZED_LOG_LEVEL"]
    if "SUPERGROK_ZED_ALLOW_REMOTE" in env:
        settings.allow_remote = _parse_bool(env["SUPERGROK_ZED_ALLOW_REMOTE"])

    key = env.get("XAI_API_KEY")
    if key is not None and key.strip():
        settings.api_key = key.strip()
    else:
        settings.api_key = None

    return settings
```

`src/supergrok_zed/logging_setup.py`:

```python
import logging
import sys


def configure_logging(level: str) -> None:
    root = logging.getLogger()
    root.handlers.clear()
    handler = logging.StreamHandler(sys.stderr)
    handler.setFormatter(
        logging.Formatter("%(asctime)s level=%(levelname)s %(message)s")
    )
    root.addHandler(handler)
    root.setLevel(getattr(logging, level.upper(), logging.INFO))
```

`src/supergrok_zed/app.py`:

```python
from __future__ import annotations

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from supergrok_zed.config import Settings, load_settings


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or load_settings()
    app = FastAPI(title="SuperGrok Zed Connector", version="0.1.0")
    app.state.settings = settings

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    return app
```

`tests/conftest.py`:

```python
import pytest

from supergrok_zed.config import Settings


@pytest.fixture
def settings() -> Settings:
    return Settings(api_key="test-key")
```

- [ ] **Step 5: Run tests to verify they pass**

```bash
cd /Users/andy/Development/supergrok-zed
source .venv/bin/activate
pytest tests/test_config.py tests/test_health.py -v
```

Expected: all PASS

- [ ] **Step 6: Commit**

```bash
cd /Users/andy/Development/supergrok-zed
git add pyproject.toml src/supergrok_zed tests
git commit -m "feat: package skeleton with config and healthz"
```

---

### Task 2: Model aliases and `/v1/models`

**Files:**
- Create: `src/supergrok_zed/models.py`
- Create: `tests/test_aliases.py`
- Modify: `src/supergrok_zed/app.py`

**Interfaces:**
- Consumes: `Settings.aliases`, `Settings.default_model`, `KNOWN_MODELS`
- Produces: `resolve_model(model: str | None, settings: Settings) -> tuple[str, str]` → `(model_in, model_out)`; `list_models(settings: Settings) -> dict` OpenAI list shape

- [ ] **Step 1: Write failing alias/models tests**

`tests/test_aliases.py`:

```python
from httpx import ASGITransport, AsyncClient

from supergrok_zed.app import create_app
from supergrok_zed.config import Settings
from supergrok_zed.models import resolve_model, list_models


def test_resolve_alias():
    s = Settings(aliases={"supergrok": "grok-4.5"}, default_model="grok-4.5")
    model_in, model_out = resolve_model("supergrok", s)
    assert model_in == "supergrok"
    assert model_out == "grok-4.5"


def test_resolve_unknown_passthrough():
    s = Settings()
    model_in, model_out = resolve_model("custom-model", s)
    assert model_in == "custom-model"
    assert model_out == "custom-model"


def test_resolve_default_when_missing():
    s = Settings(default_model="grok-4.5")
    model_in, model_out = resolve_model(None, s)
    assert model_in == ""
    assert model_out == "grok-4.5"
    model_in, model_out = resolve_model("", s)
    assert model_out == "grok-4.5"


def test_list_models_includes_aliases():
    s = Settings(aliases={"supergrok": "grok-4.5", "grok": "grok-4.5"})
    payload = list_models(s)
    ids = {m["id"] for m in payload["data"]}
    assert "supergrok" in ids
    assert "grok" in ids
    assert "grok-4.5" in ids


async def test_v1_models_endpoint():
    app = create_app(Settings())
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as client:
        r = await client.get("/v1/models")
    assert r.status_code == 200
    body = r.json()
    assert body["object"] == "list"
    assert any(m["id"] == "supergrok" for m in body["data"])
```

- [ ] **Step 2: Run tests — expect FAIL**

```bash
pytest tests/test_aliases.py -v
```

Expected: FAIL import or missing route

- [ ] **Step 3: Implement `models.py` and wire route**

`src/supergrok_zed/models.py`:

```python
from __future__ import annotations

import time

from supergrok_zed.config import KNOWN_MODELS, Settings


def resolve_model(model: str | None, settings: Settings) -> tuple[str, str]:
    raw = (model or "").strip()
    model_in = raw
    if not raw:
        return "", settings.default_model
    if raw in settings.aliases:
        return model_in, settings.aliases[raw]
    return model_in, raw


def list_models(settings: Settings) -> dict:
    ids: list[str] = []
    seen: set[str] = set()

    def add(model_id: str) -> None:
        if model_id and model_id not in seen:
            seen.add(model_id)
            ids.append(model_id)

    for alias in settings.aliases:
        add(alias)
    add(settings.default_model)
    for target in settings.aliases.values():
        add(target)
    for known in KNOWN_MODELS:
        add(known)

    created = int(time.time())
    return {
        "object": "list",
        "data": [
            {
                "id": mid,
                "object": "model",
                "created": created,
                "owned_by": "xai",
            }
            for mid in ids
        ],
    }
```

In `app.py`, import and add:

```python
from supergrok_zed.models import list_models

@app.get("/v1/models")
async def v1_models() -> dict:
    return list_models(settings)
```

- [ ] **Step 4: Run tests — expect PASS**

```bash
pytest tests/test_aliases.py -v
```

- [ ] **Step 5: Commit**

```bash
git add src/supergrok_zed/models.py src/supergrok_zed/app.py tests/test_aliases.py
git commit -m "feat: model aliases and /v1/models catalog"
```

---

### Task 3: Non-stream chat proxy + missing API key

**Files:**
- Create: `src/supergrok_zed/proxy.py`
- Create: `tests/test_chat_proxy.py`
- Modify: `src/supergrok_zed/app.py`

**Interfaces:**
- Consumes: `Settings`, `resolve_model`
- Produces: `async def proxy_chat_completions(settings: Settings, body: dict) -> Response` (Starlette/FastAPI Response); raises or returns JSONResponse for local errors

- [ ] **Step 1: Write failing chat proxy tests**

Add to `tests/test_chat_proxy.py`:

```python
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
```

- [ ] **Step 2: Run tests — expect FAIL**

```bash
pytest tests/test_chat_proxy.py -v
```

- [ ] **Step 3: Implement non-stream proxy (retries can be stubbed for next task; include basic single-attempt first, or full retry — prefer full retry helpers now so stream task reuses them)**

`src/supergrok_zed/proxy.py`:

```python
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

    async with httpx.AsyncClient(timeout=timeout) as client:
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
                            await upstream.aclose()
                            latency_ms = int((time.perf_counter() - started) * 1000)
                            log.info(
                                "event=chat_completion method=POST path=/v1/chat/completions "
                                "model_in=%s model_out=%s status=%s latency_ms=%s stream=true",
                                model_in or "(default)",
                                model_out,
                                upstream.status_code,
                                latency_ms,
                            )

                    return StreamingResponse(
                        byte_iter(),
                        status_code=upstream.status_code,
                        media_type=upstream.headers.get("content-type", "text/event-stream"),
                    )

                # non-stream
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
```

Wire in `app.py`:

```python
from supergrok_zed.proxy import proxy_chat_completions

@app.post("/v1/chat/completions")
async def chat_completions(request: Request):
    try:
        body = await request.json()
    except Exception:
        return JSONResponse(
            status_code=400,
            content={"error": {"message": "Invalid JSON body", "type": "invalid_request_error"}},
        )
    if not isinstance(body, dict):
        return JSONResponse(
            status_code=400,
            content={"error": {"message": "JSON body must be an object", "type": "invalid_request_error"}},
        )
    return await proxy_chat_completions(settings, body)
```

- [ ] **Step 4: Run non-stream tests — expect PASS**

```bash
pytest tests/test_chat_proxy.py -v -k "not stream and not retry"
```

If stream/retry tests not yet added, run full file for the tests written in this task:

```bash
pytest tests/test_chat_proxy.py -v
```

Expected: all current tests PASS

- [ ] **Step 5: Commit**

```bash
git add src/supergrok_zed/proxy.py src/supergrok_zed/app.py tests/test_chat_proxy.py
git commit -m "feat: proxy /v1/chat/completions with alias and auth"
```

---

### Task 4: Streaming and retry tests

**Files:**
- Modify: `tests/test_chat_proxy.py`
- Modify: `src/supergrok_zed/proxy.py` only if fixes needed

**Interfaces:**
- Consumes: `proxy_chat_completions` streaming path and retry loop from Task 3
- Produces: verified stream piping + 429 retry behavior

- [ ] **Step 1: Add stream and retry tests**

Append to `tests/test_chat_proxy.py`:

```python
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
```

- [ ] **Step 2: Run tests**

```bash
pytest tests/test_chat_proxy.py -v
```

Expected: PASS. If stream mock fails with respx streaming, switch mock to `httpx.Response(200, stream=...)` or use a custom transport; fix proxy if headers/content-type wrong.

- [ ] **Step 3: Commit**

```bash
git add tests/test_chat_proxy.py src/supergrok_zed/proxy.py
git commit -m "test: cover streaming chat and 429 retries"
```

---

### Task 5: CLI (`serve`, `init-config`)

**Files:**
- Create: `src/supergrok_zed/cli.py`
- Create: `tests/test_cli.py` (optional light tests for init-config)
- Create: default config template constant in `config.py` if needed

**Interfaces:**
- Consumes: `load_settings`, `create_app`, `configure_logging`, `default_config_path`
- Produces: `main(argv: list[str] | None = None) -> None` entrypoint

- [ ] **Step 1: Write init-config test**

`tests/test_cli.py`:

```python
from pathlib import Path

from supergrok_zed.cli import init_config, DEFAULT_CONFIG_TOML


def test_init_config_writes_file(tmp_path, monkeypatch):
    target = tmp_path / "config.toml"
    monkeypatch.setattr("supergrok_zed.cli.default_config_path", lambda: target)
    assert init_config() == target
    assert target.is_file()
    text = target.read_text(encoding="utf-8")
    assert "default_model" in text
    assert "supergrok" in text
    # second call does not overwrite
    target.write_text("keep=1\n", encoding="utf-8")
    init_config()
    assert target.read_text(encoding="utf-8") == "keep=1\n"
```

- [ ] **Step 2: Run — expect FAIL**

```bash
pytest tests/test_cli.py -v
```

- [ ] **Step 3: Implement CLI**

`src/supergrok_zed/cli.py`:

```python
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

import uvicorn

from supergrok_zed.app import create_app
from supergrok_zed.config import (
    default_config_path,
    default_env_file_path,
    load_settings,
)
from supergrok_zed.logging_setup import configure_logging

DEFAULT_CONFIG_TOML = """# SuperGrok Zed Connector
host = "127.0.0.1"
port = 8787
default_model = "grok-4.5"
upstream = "https://api.x.ai/v1"
request_timeout_s = 600
connect_timeout_s = 10
max_retries = 2
log_level = "info"
log_prompts = false

[aliases]
supergrok = "grok-4.5"
grok = "grok-4.5"
"""

LAUNCH_AGENT_LABEL = "com.supergrok.zed.connector"


def init_config() -> Path:
    path = default_config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        print(f"Config already exists: {path}")
        return path
    path.write_text(DEFAULT_CONFIG_TOML, encoding="utf-8")
    print(f"Wrote {path}")
    return path


def serve() -> None:
    settings = load_settings()
    configure_logging(settings.log_level)
    if settings.host in {"0.0.0.0", "::"} and not settings.allow_remote:
        print(
            "Refusing to bind on all interfaces without SUPERGROK_ZED_ALLOW_REMOTE=1",
            file=sys.stderr,
        )
        sys.exit(2)
    app = create_app(settings)
    uvicorn.run(app, host=settings.host, port=settings.port, log_level=settings.log_level.lower())


def _plist_path() -> Path:
    return Path.home() / "Library" / "LaunchAgents" / f"{LAUNCH_AGENT_LABEL}.plist"


def _resolve_executable() -> str:
    # Prefer the installed console script path
    which = shutil.which("supergrok-zed")
    if which:
        return which
    return sys.executable


def install_launchagent() -> None:
    env_file = default_env_file_path()
    if not env_file.is_file():
        print(
            f"Missing {env_file}. Create it with:\n  XAI_API_KEY=your_key\nthen chmod 600 {env_file}",
            file=sys.stderr,
        )
        sys.exit(1)

    logs = Path.home() / "Library" / "Logs" / "supergrok-zed"
    logs.mkdir(parents=True, exist_ok=True)

    exe = _resolve_executable()
    if exe.endswith("python") or exe.endswith("python3"):
        # module form
        program_args = f"""
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>-lc</string>
      <string>set -a; source "{env_file}"; set +a; exec "{sys.executable}" -m supergrok_zed.cli serve</string>
    </array>
"""
    else:
        program_args = f"""
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>-lc</string>
      <string>set -a; source "{env_file}"; set +a; exec "{exe}" serve</string>
    </array>
"""

    plist = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>{LAUNCH_AGENT_LABEL}</string>
{program_args}
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>{logs / "stdout.log"}</string>
    <key>StandardErrorPath</key>
    <string>{logs / "stderr.log"}</string>
</dict>
</plist>
"""
    dest = _plist_path()
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LAUNCH_AGENT_LABEL}"], check=False)
    dest.write_text(plist, encoding="utf-8")
    subprocess.run(["launchctl", "bootstrap", f"gui/{os.getuid()}", str(dest)], check=True)
    print(f"Installed LaunchAgent: {dest}")


def uninstall_launchagent() -> None:
    dest = _plist_path()
    subprocess.run(["launchctl", "bootout", f"gui/{os.getuid()}/{LAUNCH_AGENT_LABEL}"], check=False)
    if dest.exists():
        dest.unlink()
        print(f"Removed {dest}")
    else:
        print("LaunchAgent not installed")


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="supergrok-zed")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("serve", help="Run the connector")
    sub.add_parser("init-config", help="Write default config.toml if missing")
    sub.add_parser("install-launchagent", help="Install macOS LaunchAgent")
    sub.add_parser("uninstall-launchagent", help="Remove macOS LaunchAgent")

    args = parser.parse_args(argv)
    if args.command == "serve":
        serve()
    elif args.command == "init-config":
        init_config()
    elif args.command == "install-launchagent":
        install_launchagent()
    elif args.command == "uninstall-launchagent":
        uninstall_launchagent()
    else:
        parser.error(f"Unknown command {args.command}")


if __name__ == "__main__":
    main()
```

Ensure `python -m supergrok_zed.cli` works — add `src/supergrok_zed/__main__.py` if needed:

```python
from supergrok_zed.cli import main

if __name__ == "__main__":
    main()
```

And in `cli.py` when using `-m`, `serve` is a subcommand so `python -m supergrok_zed.cli serve` is correct.

- [ ] **Step 4: Run CLI tests and smoke serve**

```bash
pytest tests/test_cli.py -v
supergrok-zed init-config
# optional short smoke:
# XAI_API_KEY=dummy supergrok-zed serve &
# curl -s localhost:8787/healthz
```

- [ ] **Step 5: Commit**

```bash
git add src/supergrok_zed/cli.py src/supergrok_zed/__main__.py tests/test_cli.py
git commit -m "feat: CLI for serve, init-config, and launchagent"
```

---

### Task 6: LaunchAgent template + docs polish

**Files:**
- Create: `launchd/com.supergrok.zed.connector.plist.template`
- Create: `README.md`
- Modify: `.gitignore` if needed for local env notes

**Interfaces:**
- Consumes: CLI install path from Task 5
- Produces: human docs + checked-in template matching install output shape

- [ ] **Step 1: Write LaunchAgent template**

`launchd/com.supergrok.zed.connector.plist.template`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.supergrok.zed.connector</string>
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>-lc</string>
      <string>set -a; source "$HOME/.config/supergrok-zed/env"; set +a; exec SUPERGROK_ZED_BIN serve</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>HOME_LIBRARY_LOGS/supergrok-zed/stdout.log</string>
    <key>StandardErrorPath</key>
    <string>HOME_LIBRARY_LOGS/supergrok-zed/stderr.log</string>
</dict>
</plist>
```

(Note: install command generates a real plist; template is documentation/reference.)

- [ ] **Step 2: Write `README.md`**

Include:
1. What it is
2. Install with uv: `cd ... && uv venv && source .venv/bin/activate && uv pip install -e ".[dev]"`
3. `export XAI_API_KEY=...` from https://console.x.ai
4. `supergrok-zed init-config` and `supergrok-zed serve`
5. curl health + sample chat
6. Zed `language_models.openai` config pointing at `http://127.0.0.1:8787/v1` with model `supergrok`; note dummy API key if UI requires; coexistence with native `x_ai`
7. LaunchAgent: write `~/.config/supergrok-zed/env` with `XAI_API_KEY=...`, `chmod 600`, `supergrok-zed install-launchagent`
8. Security: localhost only
9. Tests: `pytest`

- [ ] **Step 3: Commit**

```bash
git add launchd README.md
git commit -m "docs: README and LaunchAgent template"
```

---

### Task 7: Full test suite + manual smoke checklist

**Files:**
- Modify: none required unless failures
- Optional: `docs/superpowers/specs/2026-07-19-supergrok-zed-connector-design.md` status line → Implemented

- [ ] **Step 1: Run full offline suite**

```bash
cd /Users/andy/Development/supergrok-zed
source .venv/bin/activate
pytest -v
```

Expected: all PASS

- [ ] **Step 2: Manual smoke against real xAI (human or agent with key in env)**

```bash
export XAI_API_KEY=...   # real key
supergrok-zed serve
# other terminal:
curl -s http://127.0.0.1:8787/healthz
curl -s http://127.0.0.1:8787/v1/models | head
curl -s http://127.0.0.1:8787/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"supergrok","messages":[{"role":"user","content":"Say hi in one word"}]}'
```

Expected: 200 responses; completion text present.

- [ ] **Step 3: Zed manual check**

1. Start connector.
2. Add OpenAI-compatible provider API URL `http://127.0.0.1:8787/v1`, model `supergrok`.
3. Send one Agent message.
4. Confirm stream works and logs show `model_in=supergrok model_out=grok-4.5`.

- [ ] **Step 4: Final commit if any fixes**

```bash
git add -A
git status
# commit only if changes:
git commit -m "fix: address smoke-test findings"
```

---

## Plan self-review

**Spec coverage**

| Spec section | Task(s) |
|--------------|---------|
| Purpose / smart connector | 1–5 |
| Endpoints health/models/chat | 1, 2, 3, 4 |
| Alias + default model | 2, 3 |
| Retries | 3, 4 |
| Config toml + env | 1, 5 |
| CLI | 5 |
| LaunchAgent | 5, 6 |
| Logging | 3 |
| Security bind rail | 5 |
| Tests listed in §14 | 1–4, 7 |
| README / Zed docs | 6 |
| Non-goals | not implemented |

**Placeholder scan:** none intentional; model ids use `grok-4.5` per spec (confirm live xAI names during Task 7 smoke if needed and adjust `KNOWN_MODELS` only).

**Type consistency:** `Settings`, `resolve_model` → `(model_in, model_out)`, `create_app(settings)`, `proxy_chat_completions(settings, body)`, `main()` CLI.

---

## Execution handoff

Plan complete and saved to `docs/superpowers/plans/2026-07-19-supergrok-zed-connector.md`.

**Two execution options:**

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks, fast iteration  
2. **Inline Execution** — execute tasks in this session with checkpoints  

Which approach?
